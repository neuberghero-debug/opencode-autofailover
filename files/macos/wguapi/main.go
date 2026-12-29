package main

// wguapi configures a wireguard-go interface through its UAPI unix socket,
// replacing the `wg` userspace tool that is not shipped on macOS.
//
// Usage:
//   wguapi -sock /var/run/wireguard/utun9.sock -private-key <b64> \
//     -peer-pubkey <b64> -endpoint host:port \
//     -allowed-ip ::/0 -persistent-keepalive 25
//
// Or pass a wg-quick-style config file:
//   wguapi -sock /var/run/wireguard/utun9.sock -conf tunnel.conf

import (
	"bufio"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"flag"
	"fmt"
	"net"
	"os"
	"strings"
)

func ipcSet(sock string, ops string) error {
	conn, err := net.Dial("unix", sock)
	if err != nil {
		return err
	}
	defer conn.Close()
	if _, err := fmt.Fprintf(conn, "set=1\n%s\n\n", ops); err != nil {
		return err
	}
	sc := bufio.NewScanner(conn)
	for sc.Scan() {
		line := sc.Text()
		if strings.HasPrefix(line, "errno=") {
			if line == "errno=0" {
				return nil
			}
			return fmt.Errorf("uapi error: %s", line)
		}
	}
	return sc.Err()
}

func ipcGet(sock string) error {
	conn, err := net.Dial("unix", sock)
	if err != nil {
		return err
	}
	defer conn.Close()
	if _, err := fmt.Fprintf(conn, "get=1\n\n"); err != nil {
		return err
	}
	sc := bufio.NewScanner(conn)
	for sc.Scan() {
		line := sc.Text()
		if strings.HasPrefix(line, "errno=") {
			if line == "errno=0" {
				return nil
			}
			return fmt.Errorf("uapi error: %s", line)
		}
		fmt.Println(line)
	}
	return sc.Err()
}

func opsFromConf(path string) (string, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	var priv, pub, endpoint, keepalive string
	var allowed []string
	section := ""
	for _, raw := range strings.Split(string(b), "\n") {
		line := strings.TrimSpace(raw)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		if strings.HasPrefix(line, "[") {
			section = line
			continue
		}
		kv := strings.SplitN(line, "=", 2)
		if len(kv) != 2 {
			continue
		}
		k, v := strings.TrimSpace(kv[0]), strings.TrimSpace(kv[1])
		switch section {
		case "[Interface]":
			if strings.EqualFold(k, "PrivateKey") {
				priv = v
			}
		case "[Peer]":
			switch strings.ToLower(k) {
			case "publickey":
				pub = v
			case "endpoint":
				endpoint = v
			case "allowedips":
				allowed = append(allowed, strings.Split(v, ",")...)
			case "persistentkeepalive":
				keepalive = v
			}
		}
	}
	if priv == "" || pub == "" || endpoint == "" {
		return "", errors.New("conf: need [Interface] PrivateKey and [Peer] PublicKey/Endpoint")
	}
	var ops []string
	ops = append(ops, "private_key="+b64hex(priv))
	ops = append(ops, "replace_peers=true")
	ops = append(ops, "public_key="+b64hex(pub))
	ops = append(ops, "endpoint="+endpoint)
	ops = append(ops, "replace_allowed_ips=true")
	for _, a := range allowed {
		ops = append(ops, "allowed_ip="+strings.TrimSpace(a))
	}
	if keepalive != "" {
		ops = append(ops, "persistent_keepalive_interval="+keepalive)
	}
	return strings.Join(ops, "\n"), nil
}

// b64hex converts a base64 32-byte key to the hex form the UAPI expects.
func b64hex(b64 string) string {
	raw, err := base64.StdEncoding.DecodeString(b64)
	if err != nil || len(raw) != 32 {
		return b64
	}
	return hex.EncodeToString(raw)
}

func main() {
	var (
		sock      = flag.String("sock", "", "UAPI socket path (required)")
		conf      = flag.String("conf", "", "wg-quick-style config file")
		priv      = flag.String("private-key", "", "interface private key (base64)")
		pub       = flag.String("peer-pubkey", "", "peer public key (base64)")
		endpoint  = flag.String("endpoint", "", "peer endpoint host:port")
		allowed   = flag.String("allowed-ip", "::/0", "comma-separated allowed IPs")
		keepalive = flag.Int("persistent-keepalive", 25, "persistent keepalive seconds")
		get       = flag.Bool("get", false, "dump interface state (handshake times, rx/tx) and exit")
	)
	flag.Parse()
	if *sock == "" {
		fmt.Fprintln(os.Stderr, "wguapi: -sock is required")
		os.Exit(1)
	}
	if *get {
		if err := ipcGet(*sock); err != nil {
			fmt.Fprintln(os.Stderr, "wguapi:", err)
			os.Exit(1)
		}
		return
	}
	var ops string
	var err error
	if *conf != "" {
		ops, err = opsFromConf(*conf)
	} else {
		if *priv == "" || *pub == "" || *endpoint == "" {
			err = errors.New("need -private-key, -peer-pubkey and -endpoint (or -conf)")
		} else {
			var o []string
			o = append(o, "private_key="+b64hex(*priv))
			o = append(o, "replace_peers=true")
			o = append(o, "public_key="+b64hex(*pub))
			o = append(o, "endpoint="+*endpoint)
			o = append(o, "replace_allowed_ips=true")
			for _, a := range strings.Split(*allowed, ",") {
				o = append(o, "allowed_ip="+strings.TrimSpace(a))
			}
			o = append(o, fmt.Sprintf("persistent_keepalive_interval=%d", *keepalive))
			ops = strings.Join(o, "\n")
		}
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "wguapi:", err)
		os.Exit(1)
	}
	if err := ipcSet(*sock, ops); err != nil {
		fmt.Fprintln(os.Stderr, "wguapi:", err)
		os.Exit(1)
	}
}
