package main

import (
	"bufio"
	"encoding/binary"
	"fmt"
	"net"
	"os"
	"strings"
	"sync/atomic"
)

var (
	blockedDomains = map[string]bool{}
	totalQueries   atomic.Uint64
	blockedQueries atomic.Uint64
)

func loadBlocklist(path string) int {
	f, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	count := 0
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		blockedDomains[strings.ToLower(line)] = true
		count++
	}
	return count
}

func isBlocked(domain string) bool {
	d := strings.TrimSuffix(strings.ToLower(domain), ".")
	if blockedDomains[d] {
		return true
	}
	parts := strings.Split(d, ".")
	for i := 1; i < len(parts)-1; i++ {
		if blockedDomains[strings.Join(parts[i:], ".")] {
			return true
		}
	}
	return false
}

func parseQName(msg []byte, offset int) (string, int) {
	var labels []string
	i := offset
	for i < len(msg) {
		l := int(msg[i])
		if l == 0 {
			return strings.Join(labels, "."), i + 1
		}
		if i+1+l > len(msg) {
			break
		}
		labels = append(labels, string(msg[i+1:i+1+l]))
		i += 1 + l
	}
	return strings.Join(labels, "."), i
}

func buildNXDomain(req []byte, qend int) []byte {
	resp := make([]byte, qend+4)
	copy(resp, req[:qend+4])
	// QR=1, AA=1, RD=1, RA=1, RCODE=3 (NXDOMAIN)
	binary.BigEndian.PutUint16(resp[2:4], 0x8583)
	binary.BigEndian.PutUint16(resp[6:8], 0)
	binary.BigEndian.PutUint16(resp[8:10], 0)
	binary.BigEndian.PutUint16(resp[10:12], 0)
	return resp
}

func buildLocalOK(req []byte, qend int) []byte {
	resp := make([]byte, qend+4+16)
	copy(resp, req[:qend+4])
	binary.BigEndian.PutUint16(resp[2:4], 0x8180) // NOERROR
	binary.BigEndian.PutUint16(resp[6:8], 1)      // 1 answer
	ans := resp[qend+4:]
	binary.BigEndian.PutUint16(ans[0:2], 0xC00C) // pointer to QNAME
	binary.BigEndian.PutUint16(ans[2:4], 1)      // Type A
	binary.BigEndian.PutUint16(ans[4:6], 1)      // Class IN
	binary.BigEndian.PutUint32(ans[6:10], 60)    // TTL
	binary.BigEndian.PutUint16(ans[10:12], 4)    // RDLENGTH
	copy(ans[12:16], []byte{127, 0, 0, 1})
	return resp
}

func main() {
	listenAddr := "127.0.0.1:53"
	blockPath := "/etc/adblock/blocklist.txt"
	if len(os.Args) > 1 {
		listenAddr = os.Args[1]
	}
	if len(os.Args) > 2 {
		blockPath = os.Args[2]
	}
	n := loadBlocklist(blockPath)
	pc, err := net.ListenPacket("udp", listenAddr)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[adblockd] bind %s failed: %v\n", listenAddr, err)
		os.Exit(1)
	}
	defer pc.Close()
	fmt.Printf("[adblockd] OS-level non-root DNS sinkhole listening on %s (%d rules loaded)\n", listenAddr, n)

	buf := make([]byte, 512)
	for {
		rlen, addr, err := pc.ReadFrom(buf)
		if err != nil || rlen < 12 {
			continue
		}
		req := buf[:rlen]
		qname, qend := parseQName(req, 12)
		if qend+4 > rlen {
			continue
		}
		totalQueries.Add(1)
		if isBlocked(qname) {
			blockedQueries.Add(1)
			pc.WriteTo(buildNXDomain(req, qend), addr)
		} else {
			pc.WriteTo(buildLocalOK(req, qend), addr)
		}
	}
}
