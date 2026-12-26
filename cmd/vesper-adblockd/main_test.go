package main

import (
	"encoding/binary"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func buildTestQuery(id uint16, domain string, qtype uint16) []byte {
	var msg []byte
	hdr := make([]byte, 12)
	binary.BigEndian.PutUint16(hdr[0:2], id)
	binary.BigEndian.PutUint16(hdr[2:4], 0x0100) // RD=1
	binary.BigEndian.PutUint16(hdr[4:6], 1)      // QDCOUNT=1
	msg = append(msg, hdr...)
	for _, label := range strings.Split(strings.TrimSuffix(domain, "."), ".") {
		msg = append(msg, byte(len(label)))
		msg = append(msg, []byte(label)...)
	}
	msg = append(msg, 0)
	tail := make([]byte, 4)
	binary.BigEndian.PutUint16(tail[0:2], qtype)
	binary.BigEndian.PutUint16(tail[2:4], 1) // IN
	msg = append(msg, tail...)
	return msg
}

func startMockUpstream(t *testing.T, replyIP [4]byte) (string, func()) {
	t.Helper()
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("mock upstream listen: %v", err)
	}
	go func() {
		buf := make([]byte, 4096)
		for {
			n, addr, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			_, _, qend, ok := parseQuestion(buf[:n])
			if !ok {
				continue
			}
			resp := make([]byte, qend+16)
			copy(resp, buf[:qend])
			binary.BigEndian.PutUint16(resp[2:4], 0x8180)
			binary.BigEndian.PutUint16(resp[6:8], 1)
			ans := resp[qend:]
			binary.BigEndian.PutUint16(ans[0:2], 0xC00C)
			binary.BigEndian.PutUint16(ans[2:4], 1)
			binary.BigEndian.PutUint16(ans[4:6], 1)
			binary.BigEndian.PutUint32(ans[6:10], 120)
			binary.BigEndian.PutUint16(ans[10:12], 4)
			copy(ans[12:16], replyIP[:])
			_, _ = pc.WriteTo(resp, addr)
		}
	}()
	return pc.LocalAddr().String(), func() { pc.Close() }
}

func TestBlocklistAndForwarding(t *testing.T) {
	tmp := t.TempDir()
	blPath := filepath.Join(tmp, "blocklist.txt")
	content := "# test\ndoubleclick.net\n0.0.0.0 ads.example.com\n127.0.0.1 localhost\n"
	if err := os.WriteFile(blPath, []byte(content), 0644); err != nil {
		t.Fatal(err)
	}

	upstreamAddr, stopUpstream := startMockUpstream(t, [4]byte{93, 184, 216, 34})
	defer stopUpstream()

	srv := NewAdblockServer([]string{upstreamAddr})
	count, err := srv.LoadBlocklist(blPath)
	if err != nil {
		t.Fatalf("LoadBlocklist: %v", err)
	}
	if count != 2 {
		t.Fatalf("expected 2 rules, got %d", count)
	}

	if !srv.IsBlocked("doubleclick.net") || !srv.IsBlocked("sub.doubleclick.net") || !srv.IsBlocked("ads.example.com") {
		t.Fatalf("expected blocked domains to match")
	}
	if srv.IsBlocked("example.com") || srv.IsBlocked("localhost") {
		t.Fatalf("unexpected block for allowed domain")
	}

	// Start real UDP listener for AdblockServer
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer pc.Close()
	go func() { _ = srv.ServeUDP(pc) }()

	conn, err := net.DialTimeout("udp", pc.LocalAddr().String(), 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(2 * time.Second))

	// 1. Blocked A query -> 0.0.0.0
	if _, err := conn.Write(buildTestQuery(0x1111, "sub.doubleclick.net", 1)); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 512)
	n, err := conn.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	if got := buf[n-4 : n]; got[0] != 0 || got[1] != 0 || got[2] != 0 || got[3] != 0 {
		t.Fatalf("expected 0.0.0.0 for blocked A query, got %v", got)
	}

	// 2. Blocked TXT query -> NXDOMAIN (RCODE=3)
	if _, err := conn.Write(buildTestQuery(0x2222, "ads.example.com", 16)); err != nil {
		t.Fatal(err)
	}
	n, err = conn.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	if rcode := binary.BigEndian.Uint16(buf[2:4]) & 0x000F; rcode != 3 {
		t.Fatalf("expected NXDOMAIN (3) for blocked TXT query, got %d", rcode)
	}

	// 3. Allowed A query -> forwarded to mock upstream -> 93.184.216.34
	if _, err := conn.Write(buildTestQuery(0x3333, "example.com", 1)); err != nil {
		t.Fatal(err)
	}
	n, err = conn.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	if got := buf[n-4 : n]; got[0] != 93 || got[1] != 184 || got[2] != 216 || got[3] != 34 {
		t.Fatalf("expected 93.184.216.34 from upstream, got %v", got)
	}

	// 4. Stats HTTP endpoint
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/stats", nil)
	srv.StatsHandler().ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 from /stats, got %d", rec.Code)
	}
	var st StatsSnapshot
	if err := json.Unmarshal(rec.Body.Bytes(), &st); err != nil {
		t.Fatal(err)
	}
	if st.Rules != 2 || st.TotalQueries != 3 || st.BlockedQueries != 2 || st.AllowedQueries != 1 {
		t.Fatalf("unexpected stats: %+v", st)
	}
}
