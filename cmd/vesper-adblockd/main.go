package main

import (
	"bufio"
	"encoding/binary"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const version = "0.2.0"

type AdblockServer struct {
	mu             sync.RWMutex
	blockedDomains map[string]struct{}
	upstreams      []string
	upstreamTimeout time.Duration
	startTime      time.Time

	totalQueries   atomic.Uint64
	blockedQueries atomic.Uint64
	allowedQueries atomic.Uint64
	upstreamErrors atomic.Uint64
}

func NewAdblockServer(upstreams []string) *AdblockServer {
	if len(upstreams) == 0 {
		upstreams = []string{"1.1.1.1:53", "9.9.9.9:53"}
	}
	return &AdblockServer{
		blockedDomains:  make(map[string]struct{}, 65536),
		upstreams:       upstreams,
		upstreamTimeout: 3 * time.Second,
		startTime:       time.Now(),
	}
}

func (s *AdblockServer) LoadBlocklist(path string) (int, error) {
	f, err := os.Open(path)
	if err != nil {
		return 0, err
	}
	defer f.Close()

	domains := make(map[string]struct{}, 65536)
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 64*1024), 1024*1024)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if idx := strings.IndexByte(line, '#'); idx >= 0 {
			line = strings.TrimSpace(line[:idx])
		}
		fields := strings.Fields(line)
		var d string
		if len(fields) == 1 {
			d = fields[0]
		} else if len(fields) >= 2 && (fields[0] == "0.0.0.0" || fields[0] == "127.0.0.1") {
			d = fields[1]
		} else {
			continue
		}
		d = strings.TrimSuffix(strings.ToLower(d), ".")
		if d == "" || d == "localhost" || d == "0.0.0.0" || !strings.Contains(d, ".") {
			continue
		}
		domains[d] = struct{}{}
	}
	if err := sc.Err(); err != nil {
		return 0, err
	}

	s.mu.Lock()
	s.blockedDomains = domains
	s.mu.Unlock()
	return len(domains), nil
}

func (s *AdblockServer) RuleCount() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return len(s.blockedDomains)
}

func (s *AdblockServer) IsBlocked(domain string) bool {
	d := strings.TrimSuffix(strings.ToLower(strings.TrimSpace(domain)), ".")
	if d == "" {
		return false
	}
	s.mu.RLock()
	defer s.mu.RUnlock()

	if _, ok := s.blockedDomains[d]; ok {
		return true
	}
	for idx := strings.IndexByte(d, '.'); idx >= 0; idx = strings.IndexByte(d, '.') {
		d = d[idx+1:]
		if !strings.Contains(d, ".") {
			break
		}
		if _, ok := s.blockedDomains[d]; ok {
			return true
		}
	}
	return false
}

// parseQuestion extracts QNAME, QTYPE, and the byte offset immediately after the question section.
func parseQuestion(msg []byte) (qname string, qtype uint16, qend int, ok bool) {
	if len(msg) < 12 {
		return "", 0, 0, false
	}
	qdcount := binary.BigEndian.Uint16(msg[4:6])
	if qdcount == 0 {
		return "", 0, 0, false
	}
	var labels []string
	i := 12
	for i < len(msg) {
		l := int(msg[i])
		if l == 0 {
			i++
			if i+4 > len(msg) {
				return "", 0, 0, false
			}
			qtype = binary.BigEndian.Uint16(msg[i : i+2])
			return strings.Join(labels, "."), qtype, i + 4, true
		}
		if l&0xC0 != 0 || i+1+l > len(msg) {
			return "", 0, 0, false
		}
		labels = append(labels, string(msg[i+1:i+1+l]))
		i += 1 + l
	}
	return "", 0, 0, false
}

func buildBlockedResponse(req []byte, qtype uint16, qend int) []byte {
	// For A (1) -> 0.0.0.0, for AAAA (28) -> ::, for other types -> NXDOMAIN
	switch qtype {
	case 1: // A
		resp := make([]byte, qend+16)
		copy(resp, req[:qend])
		flags := uint16(0x8180) | (binary.BigEndian.Uint16(req[2:4]) & 0x0100)
		binary.BigEndian.PutUint16(resp[2:4], flags)
		binary.BigEndian.PutUint16(resp[4:6], 1)
		binary.BigEndian.PutUint16(resp[6:8], 1)
		binary.BigEndian.PutUint16(resp[8:10], 0)
		binary.BigEndian.PutUint16(resp[10:12], 0)
		ans := resp[qend:]
		binary.BigEndian.PutUint16(ans[0:2], 0xC00C) // pointer to QNAME at offset 12
		binary.BigEndian.PutUint16(ans[2:4], 1)      // Type A
		binary.BigEndian.PutUint16(ans[4:6], 1)      // Class IN
		binary.BigEndian.PutUint32(ans[6:10], 60)    // TTL 60s
		binary.BigEndian.PutUint16(ans[10:12], 4)    // RDLENGTH 4
		// ans[12:16] is already 0.0.0.0
		return resp
	case 28: // AAAA
		resp := make([]byte, qend+28)
		copy(resp, req[:qend])
		flags := uint16(0x8180) | (binary.BigEndian.Uint16(req[2:4]) & 0x0100)
		binary.BigEndian.PutUint16(resp[2:4], flags)
		binary.BigEndian.PutUint16(resp[4:6], 1)
		binary.BigEndian.PutUint16(resp[6:8], 1)
		binary.BigEndian.PutUint16(resp[8:10], 0)
		binary.BigEndian.PutUint16(resp[10:12], 0)
		ans := resp[qend:]
		binary.BigEndian.PutUint16(ans[0:2], 0xC00C)
		binary.BigEndian.PutUint16(ans[2:4], 28)  // Type AAAA
		binary.BigEndian.PutUint16(ans[4:6], 1)   // Class IN
		binary.BigEndian.PutUint32(ans[6:10], 60) // TTL 60s
		binary.BigEndian.PutUint16(ans[10:12], 16)
		// ans[12:28] is already ::
		return resp
	default: // NXDOMAIN
		resp := make([]byte, qend)
		copy(resp, req[:qend])
		flags := uint16(0x8183) | (binary.BigEndian.Uint16(req[2:4]) & 0x0100)
		binary.BigEndian.PutUint16(resp[2:4], flags)
		binary.BigEndian.PutUint16(resp[4:6], 1)
		binary.BigEndian.PutUint16(resp[6:8], 0)
		binary.BigEndian.PutUint16(resp[8:10], 0)
		binary.BigEndian.PutUint16(resp[10:12], 0)
		return resp
	}
}

func buildServFail(req []byte, qend int) []byte {
	if qend < 12 || qend > len(req) {
		qend = len(req)
	}
	resp := make([]byte, qend)
	copy(resp, req[:qend])
	flags := uint16(0x8182) | (binary.BigEndian.Uint16(req[2:4]) & 0x0100)
	binary.BigEndian.PutUint16(resp[2:4], flags)
	binary.BigEndian.PutUint16(resp[6:8], 0)
	binary.BigEndian.PutUint16(resp[8:10], 0)
	binary.BigEndian.PutUint16(resp[10:12], 0)
	return resp
}

func (s *AdblockServer) forwardUDP(req []byte) ([]byte, error) {
	var lastErr error
	for _, upstream := range s.upstreams {
		conn, err := net.DialTimeout("udp", upstream, s.upstreamTimeout)
		if err != nil {
			lastErr = err
			continue
		}
		_ = conn.SetDeadline(time.Now().Add(s.upstreamTimeout))
		if _, err := conn.Write(req); err != nil {
			conn.Close()
			lastErr = err
			continue
		}
		respBuf := make([]byte, 4096)
		n, err := conn.Read(respBuf)
		conn.Close()
		if err != nil {
			lastErr = err
			continue
		}
		return respBuf[:n], nil
	}
	if lastErr == nil {
		lastErr = fmt.Errorf("no upstream DNS servers configured")
	}
	return nil, lastErr
}

func (s *AdblockServer) HandleDNS(req []byte) []byte {
	qname, qtype, qend, ok := parseQuestion(req)
	if !ok {
		return buildServFail(req, len(req))
	}
	s.totalQueries.Add(1)
	if s.IsBlocked(qname) {
		s.blockedQueries.Add(1)
		return buildBlockedResponse(req, qtype, qend)
	}
	s.allowedQueries.Add(1)
	resp, err := s.forwardUDP(req)
	if err != nil {
		s.upstreamErrors.Add(1)
		return buildServFail(req, qend)
	}
	return resp
}

func (s *AdblockServer) ServeUDP(pc net.PacketConn) error {
	buf := make([]byte, 4096)
	for {
		n, addr, err := pc.ReadFrom(buf)
		if err != nil {
			return err
		}
		if n < 12 {
			continue
		}
		req := make([]byte, n)
		copy(req, buf[:n])
		go func(payload []byte, dst net.Addr) {
			resp := s.HandleDNS(payload)
			if len(resp) > 0 {
				_, _ = pc.WriteTo(resp, dst)
			}
		}(req, addr)
	}
}

func (s *AdblockServer) ServeTCP(ln net.Listener) error {
	for {
		conn, err := ln.Accept()
		if err != nil {
			return err
		}
		go func(c net.Conn) {
			defer c.Close()
			_ = c.SetDeadline(time.Now().Add(5 * time.Second))
			lenBuf := make([]byte, 2)
			if _, err := io.ReadFull(c, lenBuf); err != nil {
				return
			}
			msgLen := int(binary.BigEndian.Uint16(lenBuf))
			if msgLen < 12 || msgLen > 4096 {
				return
			}
			req := make([]byte, msgLen)
			if _, err := io.ReadFull(c, req); err != nil {
				return
			}
			resp := s.HandleDNS(req)
			if len(resp) == 0 {
				return
			}
			out := make([]byte, 2+len(resp))
			binary.BigEndian.PutUint16(out[0:2], uint16(len(resp)))
			copy(out[2:], resp)
			_, _ = c.Write(out)
		}(conn)
	}
}

type StatsSnapshot struct {
	Status         string   `json:"status"`
	Version        string   `json:"version"`
	Rules          int      `json:"rules"`
	TotalQueries   uint64   `json:"total_queries"`
	BlockedQueries uint64   `json:"blocked_queries"`
	AllowedQueries uint64   `json:"allowed_queries"`
	UpstreamErrors uint64   `json:"upstream_errors"`
	Upstreams      []string `json:"upstreams"`
	UptimeSec      int64    `json:"uptime_sec"`
}

func (s *AdblockServer) Stats() StatsSnapshot {
	return StatsSnapshot{
		Status:         "ok",
		Version:        version,
		Rules:          s.RuleCount(),
		TotalQueries:   s.totalQueries.Load(),
		BlockedQueries: s.blockedQueries.Load(),
		AllowedQueries: s.allowedQueries.Load(),
		UpstreamErrors: s.upstreamErrors.Load(),
		Upstreams:      s.upstreams,
		UptimeSec:      int64(time.Since(s.startTime).Seconds()),
	}
}

func (s *AdblockServer) StatsHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok\n"))
	})
	mux.HandleFunc("/stats", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(s.Stats())
	})
	return mux
}

func main() {
	listenAddr := flag.String("listen", "127.0.0.1:53", "UDP/TCP address to listen on")
	blockPath := flag.String("blocklist", "/etc/adblock/blocklist.txt", "Path to domain blocklist")
	upstreamStr := flag.String("upstream", "1.1.1.1:53,9.9.9.9:53", "Comma-separated upstream DNS servers")
	statsAddr := flag.String("stats", "127.0.0.1:8053", "HTTP stats listen address (empty to disable)")
	flag.Parse()

	// Backwards-compatible positional args: prism-adblockd [listenAddr] [blockPath]
	args := flag.Args()
	if len(args) > 0 {
		*listenAddr = args[0]
	}
	if len(args) > 1 {
		*blockPath = args[1]
	}

	var upstreams []string
	for _, u := range strings.Split(*upstreamStr, ",") {
		u = strings.TrimSpace(u)
		if u != "" {
			if !strings.Contains(u, ":") {
				u += ":53"
			}
			upstreams = append(upstreams, u)
		}
	}

	srv := NewAdblockServer(upstreams)
	n, err := srv.LoadBlocklist(*blockPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[prism-adblockd] warning: could not load %s: %v\n", *blockPath, err)
	}

	pc, err := net.ListenPacket("udp", *listenAddr)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[prism-adblockd] udp bind %s failed: %v\n", *listenAddr, err)
		os.Exit(1)
	}
	defer pc.Close()

	if ln, err := net.Listen("tcp", *listenAddr); err == nil {
		defer ln.Close()
		go func() { _ = srv.ServeTCP(ln) }()
	}

	if *statsAddr != "" {
		if httpLn, err := net.Listen("tcp", *statsAddr); err == nil {
			go func() { _ = http.Serve(httpLn, srv.StatsHandler()) }()
			fmt.Printf("[prism-adblockd] stats HTTP listening on http://%s/stats\n", *statsAddr)
		}
	}

	fmt.Printf("[prism-adblockd] v%s listening on %s (%d rules, upstream=%v)\n", version, *listenAddr, n, upstreams)
	if err := srv.ServeUDP(pc); err != nil {
		fmt.Fprintf(os.Stderr, "[prism-adblockd] serve error: %v\n", err)
		os.Exit(1)
	}
}
