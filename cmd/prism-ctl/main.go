package main

import (
	"archive/zip"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"strings"
	"time"
)

const version = "0.2.0"

type ohosModuleJSON struct {
	App struct {
		BundleName  string `json:"bundleName"`
		VersionName string `json:"versionName"`
		Vendor      string `json:"vendor"`
	} `json:"app"`
	Module struct {
		Name        string   `json:"name"`
		Type        string   `json:"type"`
		MainElement string   `json:"mainElement"`
		DeviceTypes []string `json:"deviceTypes"`
	} `json:"module"`
}

func usage() {
	fmt.Printf("PrismOS Control CLI v%s\n\n", version)
	fmt.Println("Usage:")
	fmt.Println("  prism-ctl adblock status             Show live prism-adblockd stats")
	fmt.Println("  prism-ctl adblock test <domain>      Query 127.0.0.1:53 for <domain>")
	fmt.Println("  prism-ctl pc <exe-or-binary> [args]  Run Windows .exe via real Wine, or native Linux binary")
	fmt.Println("  prism-ctl android <init|start|stop|status|install <apk>>  Manage real Waydroid Android container")
	fmt.Println("  prism-ctl ohos inspect <file.hap>    Inspect OpenHarmony Stage-model .hap bundle metadata")
	fmt.Println("  prism-ctl idroid-guide               Honest requirements for running iOS apps via tiann/iDroid")
}

func adblockStatus() int {
	client := &http.Client{Timeout: 2 * time.Second}
	resp, err := client.Get("http://127.0.0.1:8053/stats")
	if err != nil {
		fmt.Fprintf(os.Stderr, "[adblock] prism-adblockd stats unreachable at 127.0.0.1:8053: %v\n", err)
		return 1
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	var pretty map[string]any
	if json.Unmarshal(body, &pretty) == nil {
		out, _ := json.MarshalIndent(pretty, "", "  ")
		fmt.Println(string(out))
		return 0
	}
	fmt.Println(string(body))
	return 0
}

func adblockTest(domain string) int {
	conn, err := net.DialTimeout("udp", "127.0.0.1:53", 3*time.Second)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[adblock] dial 127.0.0.1:53 failed: %v\n", err)
		return 1
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(3 * time.Second))

	var msg []byte
	hdr := make([]byte, 12)
	binary.BigEndian.PutUint16(hdr[0:2], 0x4242)
	binary.BigEndian.PutUint16(hdr[2:4], 0x0100)
	binary.BigEndian.PutUint16(hdr[4:6], 1)
	msg = append(msg, hdr...)
	for _, lbl := range strings.Split(strings.TrimSuffix(domain, "."), ".") {
		msg = append(msg, byte(len(lbl)))
		msg = append(msg, []byte(lbl)...)
	}
	msg = append(msg, 0, 0, 1, 0, 1) // QTYPE=A, QCLASS=IN

	if _, err := conn.Write(msg); err != nil {
		fmt.Fprintf(os.Stderr, "[adblock] send failed: %v\n", err)
		return 1
	}
	buf := make([]byte, 512)
	n, err := conn.Read(buf)
	if err != nil || n < 12 {
		fmt.Fprintf(os.Stderr, "[adblock] read failed: %v\n", err)
		return 1
	}
	rcode := binary.BigEndian.Uint16(buf[2:4]) & 0x000F
	ancount := binary.BigEndian.Uint16(buf[6:8])
	if rcode == 3 {
		fmt.Printf("[BLOCKED] %s -> NXDOMAIN\n", domain)
		return 0
	}
	if ancount > 0 && n >= 16 {
		ip := net.IP(buf[n-4 : n])
		if ip.Equal(net.IPv4zero) {
			fmt.Printf("[BLOCKED] %s -> 0.0.0.0 (sinkholed)\n", domain)
			return 0
		}
		fmt.Printf("[ALLOWED] %s -> %s (resolved via upstream DNS)\n", domain, ip.String())
		return 0
	}
	fmt.Printf("[DNS] %s -> RCODE=%d ANCOUNT=%d\n", domain, rcode, ancount)
	return 0
}

func runPC(args []string) int {
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, "Usage: prism-ctl pc <path-to-exe-or-linux-binary> [args...]")
		return 1
	}
	target := args[0]
	var cmd *exec.Cmd
	lower := strings.ToLower(target)
	if strings.HasSuffix(lower, ".exe") || strings.HasSuffix(lower, ".msi") {
		wineBin, err := exec.LookPath("wine")
		if err != nil {
			wineBin, err = exec.LookPath("wine64")
		}
		if err != nil {
			fmt.Fprintln(os.Stderr, "[pc] Wine is not installed in PATH.")
			return 1
		}
		cmd = exec.Command(wineBin, args...)
	} else {
		cmd = exec.Command(target, args[1:]...)
	}
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok {
			return exitErr.ExitCode()
		}
		fmt.Fprintf(os.Stderr, "[pc] exec failed: %v\n", err)
		return 1
	}
	return 0
}

func runAndroid(args []string) int {
	wrapper := "/usr/local/bin/prism-android"
	if _, err := os.Stat(wrapper); err == nil {
		cmd := exec.Command(wrapper, args...)
		cmd.Stdin = os.Stdin
		cmd.Stdout = os.Stdout
		cmd.Stderr = os.Stderr
		if err := cmd.Run(); err != nil {
			if exitErr, ok := err.(*exec.ExitError); ok {
				return exitErr.ExitCode()
			}
			fmt.Fprintf(os.Stderr, "[android] failed: %v\n", err)
			return 1
		}
		return 0
	}
	waydroidBin, err := exec.LookPath("waydroid")
	if err != nil {
		fmt.Fprintln(os.Stderr, "[android] waydroid is not installed on this system.")
		return 1
	}
	cmd := exec.Command(waydroidBin, args...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok {
			return exitErr.ExitCode()
		}
		return 1
	}
	return 0
}

func inspectHap(path string) int {
	zr, err := zip.OpenReader(path)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[ohos] open %s failed: %v\n", path, err)
		return 1
	}
	defer zr.Close()
	for _, f := range zr.File {
		if f.Name == "module.json" {
			rc, err := f.Open()
			if err != nil {
				fmt.Fprintf(os.Stderr, "[ohos] read module.json failed: %v\n", err)
				return 1
			}
			defer rc.Close()
			var m ohosModuleJSON
			if err := json.NewDecoder(rc).Decode(&m); err != nil {
				fmt.Fprintf(os.Stderr, "[ohos] parse module.json failed: %v\n", err)
				return 1
			}
			fmt.Printf("OpenHarmony HAP: %s\n", path)
			fmt.Printf("  Bundle:  %s (%s)\n", m.App.BundleName, m.App.VersionName)
			fmt.Printf("  Vendor:  %s\n", m.App.Vendor)
			fmt.Printf("  Module:  %s (%s, entry=%s)\n", m.Module.Name, m.Module.Type, m.Module.MainElement)
			fmt.Printf("  Devices: %s\n", strings.Join(m.Module.DeviceTypes, ", "))
			fmt.Println("  Note:    Native OpenHarmony ArkUI/ArkTS execution requires an OpenHarmony runtime; x86_64 Linux supports metadata inspection only.")
			return 0
		}
	}
	fmt.Fprintf(os.Stderr, "[ohos] %s does not contain module.json\n", path)
	return 1
}

func idroidGuide() {
	fmt.Println("PrismOS iOS App Runtime Guide (tiann/iDroid)")
	fmt.Println("---------------------------------------------")
	fmt.Println("Upstream project: https://github.com/tiann/iDroid")
	fmt.Println("")
	fmt.Println("Honest platform requirements:")
	fmt.Println("  - iDroid executes ARM64 Mach-O iOS binaries directly on an ARM64 Linux/Android host.")
	fmt.Println("  - It does NOT run natively on x86_64 PCs without ARM64 hardware.")
	fmt.Println("  - On an unjailbroken iPhone, iOS's app sandbox blocks booting another OS or")
	fmt.Println("    running foreign binaries; use PrismOS-AdBlock.mobileconfig for real system-wide")
	fmt.Println("    encrypted DNS ad blocking on iOS instead.")
}

func main() {
	if len(os.Args) < 2 {
		usage()
		os.Exit(1)
	}
	switch os.Args[1] {
	case "adblock":
		if len(os.Args) < 3 {
			usage()
			os.Exit(1)
		}
		switch os.Args[2] {
		case "status":
			os.Exit(adblockStatus())
		case "test":
			if len(os.Args) < 4 {
				fmt.Fprintln(os.Stderr, "Usage: prism-ctl adblock test <domain>")
				os.Exit(1)
			}
			os.Exit(adblockTest(os.Args[3]))
		default:
			usage()
			os.Exit(1)
		}
	case "pc":
		os.Exit(runPC(os.Args[2:]))
	case "android":
		os.Exit(runAndroid(os.Args[2:]))
	case "ohos":
		if len(os.Args) < 4 || os.Args[2] != "inspect" {
			fmt.Fprintln(os.Stderr, "Usage: prism-ctl ohos inspect <file.hap>")
			os.Exit(1)
		}
		os.Exit(inspectHap(os.Args[3]))
	case "idroid-guide":
		idroidGuide()
	default:
		usage()
		os.Exit(1)
	}
}
