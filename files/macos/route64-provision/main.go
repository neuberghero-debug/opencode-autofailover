package main

// route64-provision provisions a free Route64 tunnelbroker WireGuard tunnel
// fully automatically: disposable e-mail (emailnator), Route64 signup with
// ALTCHA proof-of-work, e-mail confirmation, login and tunnel creation.
// All state lives in one JSON file so the tool is idempotent and resumable.
//
// Exit codes:
//   0 = tunnel provisioned, config written
//   2 = pending (waiting for e-mail or new-account review) - retry later
//   1 = error

import (
	"bytes"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	managerBase   = "https://manager.route64.org"
	emailnatorAPI = "https://www.emailnator.com/api"
	userAgent     = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"

	defaultInterfaceID = "47" // r1-fra-de, default PoP
	pollAttempts       = 10
	pollInterval       = 15 * time.Second
)

type state struct {
	Email          string `json:"email,omitempty"`
	Username       string `json:"username,omitempty"`
	Password       string `json:"password,omitempty"`
	WGPrivateKey   string `json:"wg_private_key,omitempty"`
	WGPublicKey    string `json:"wg_public_key,omitempty"`
	EmailConfirmed bool   `json:"email_confirmed,omitempty"`
	AccountChecked bool   `json:"account_checked,omitempty"`
	TunnelCreated  bool   `json:"tunnel_created,omitempty"`
	TunnelURL      string `json:"tunnel_url,omitempty"`
	InterfaceID    string `json:"interface_id,omitempty"`
}

type result struct {
	Endpoint       string   `json:"endpoint"`        // host:port of the Route64 WG listener
	ServerPubKey   string   `json:"server_pubkey"`   // [Peer] PublicKey
	ClientAddress  string   `json:"client_address"`  // [Interface] Address
	RoutedPrefixes []string `json:"routed_prefixes"` // subnets routed to this tunnel
	TunnelURL      string   `json:"tunnel_url"`
}

var errPending = errors.New("pending")

type client struct {
	hc *http.Client
}

func newClient() *client {
	jar, _ := cookiejar.New(nil)
	return &client{hc: &http.Client{
		Jar:     jar,
		Timeout: 45 * time.Second,
	}}
}

func (c *client) get(u string) (string, string, error) {
	req, err := http.NewRequest("GET", u, nil)
	if err != nil {
		return "", "", err
	}
	req.Header.Set("User-Agent", userAgent)
	resp, err := c.hc.Do(req)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	return string(b), resp.Request.URL.String(), err
}

func (c *client) postForm(u string, form url.Values, referer string) (string, string, error) {
	req, err := http.NewRequest("POST", u, strings.NewReader(form.Encode()))
	if err != nil {
		return "", "", err
	}
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	if referer != "" {
		req.Header.Set("Referer", referer)
	}
	resp, err := c.hc.Do(req)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	return string(b), resp.Request.URL.String(), err
}

func (c *client) postRaw(u, body, contentType, referer, csrf string) (string, error) {
	req, err := http.NewRequest("POST", u, strings.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("Content-Type", contentType)
	if referer != "" {
		req.Header.Set("Referer", referer)
	}
	if csrf != "" {
		req.Header.Set("X-CSRFToken", csrf)
	}
	resp, err := c.hc.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	return string(b), err
}

func inputVal(page, name string) string {
	m := regexp.MustCompile(`name="` + regexp.QuoteMeta(name) + `"[^>]*value="([^"]*)"`).FindStringSubmatch(page)
	if m == nil {
		m = regexp.MustCompile(`value="([^"]*)"[^>]*name="` + regexp.QuoteMeta(name) + `"`).FindStringSubmatch(page)
	}
	if m == nil {
		return ""
	}
	return m[1]
}

// ---------- emailnator ----------

func generateEmail() (string, error) {
	c := newClient()
	body := `{"ids":[2,3]}`
	req, err := http.NewRequest("POST", emailnatorAPI+"/generate-email", strings.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Origin", "https://www.emailnator.com")
	req.Header.Set("Referer", "https://www.emailnator.com/")
	req.Header.Set("User-Agent", userAgent)
	resp, err := c.hc.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	var out struct {
		Status string `json:"status"`
		Email  string `json:"email"`
		Error  string `json:"error"`
	}
	if err := json.Unmarshal(b, &out); err != nil {
		return "", fmt.Errorf("emailnator response: %w", err)
	}
	if out.Email == "" {
		return "", fmt.Errorf("emailnator: %s", strings.TrimSpace(string(b))[:200])
	}
	return out.Email, nil
}

func fetchMessages(email string) ([]struct {
	ID      string `json:"id"`
	From    string `json:"from"`
	Subject string `json:"subject"`
}, error) {
	c := newClient()
	body, _ := json.Marshal(map[string]any{"email": email, "limit": 20})
	req, err := http.NewRequest("POST", emailnatorAPI+"/message-list", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Origin", "https://www.emailnator.com")
	req.Header.Set("Referer", "https://www.emailnator.com/")
	req.Header.Set("User-Agent", userAgent)
	resp, err := c.hc.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	var out struct {
		Status   string `json:"status"`
		Messages []struct {
			ID      string `json:"id"`
			From    string `json:"from"`
			Subject string `json:"subject"`
		} `json:"messages"`
	}
	if err := json.Unmarshal(b, &out); err != nil {
		return nil, err
	}
	return out.Messages, nil
}

func fetchMessage(id string) (string, error) {
	c := newClient()
	req, err := http.NewRequest("GET", emailnatorAPI+"/message/"+url.PathEscape(id), nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Referer", "https://www.emailnator.com/")
	req.Header.Set("User-Agent", userAgent)
	resp, err := c.hc.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	var out struct {
		Content string `json:"content"`
	}
	if err := json.Unmarshal(b, &out); err != nil {
		return "", err
	}
	return out.Content, nil
}

var confirmRe = regexp.MustCompile(`https?://manager\.route64\.org/account/confirm-email/[A-Za-z0-9:_-]+/`)
var helloRe = regexp.MustCompile(`Hello ([A-Za-z0-9_-]+),`)

func waitForConfirmMail(email string) (confirmURL, username string, err error) {
	for i := 0; i < pollAttempts; i++ {
		msgs, err := fetchMessages(email)
		if err == nil {
			for _, m := range msgs {
				if !strings.Contains(m.From, "route64") && !strings.Contains(m.Subject, "route64") {
					continue
				}
				content, err := fetchMessage(m.ID)
				if err != nil {
					continue
				}
				if u := confirmRe.FindString(content); u != "" {
					un := ""
					if hm := helloRe.FindStringSubmatch(content); hm != nil {
						un = hm[1]
					}
					return u, un, nil
				}
			}
		}
		time.Sleep(pollInterval)
	}
	return "", "", errPending
}

// ---------- altcha ----------

type altchaChallenge struct {
	Algorithm string `json:"algorithm"`
	Challenge string `json:"challenge"`
	MaxNumber int64  `json:"maxNumber"`
	Salt      string `json:"salt"`
	Signature string `json:"signature"`
}

func solveAltcha(ch *altchaChallenge) (string, error) {
	t0 := time.Now()
	for i := int64(0); i <= ch.MaxNumber; i++ {
		sum := sha256.Sum256([]byte(ch.Salt + strconv.FormatInt(i, 10)))
		if hex.EncodeToString(sum[:]) == ch.Challenge {
			payload, _ := json.Marshal(map[string]any{
				"algorithm": ch.Algorithm,
				"challenge": ch.Challenge,
				"number":    i,
				"salt":      ch.Salt,
				"signature": ch.Signature,
				"took":      time.Since(t0).Milliseconds(),
			})
			return base64.StdEncoding.EncodeToString(payload), nil
		}
	}
	return "", errors.New("altcha: no solution found")
}

// ---------- route64 ----------

func signup(c *client, email string) (username, password string, err error) {
	page, _, err := c.get(managerBase + "/account/signup/?next=%2F")
	if err != nil {
		return "", "", err
	}
	csrf := inputVal(page, "csrfmiddlewaretoken")
	bid := ""
	if m := regexp.MustCompile(`data-browser-id="([^"]+)"`).FindStringSubmatch(page); m != nil {
		bid = m[1]
	}
	if csrf == "" {
		return "", "", errors.New("signup: no csrf token")
	}

	// ALTCHA proof-of-work challenge (canonical GET, POST fallback)
	chBody, _, err := c.get(managerBase + "/account/challenge/signup/")
	var ch altchaChallenge
	if err != nil || json.Unmarshal([]byte(chBody), &ch) != nil || ch.Salt == "" {
		chBody, err = c.postRaw(managerBase+"/account/challenge/signup/", "", "text/plain",
			managerBase+"/account/signup/?next=%2F", "")
		if err != nil {
			return "", "", fmt.Errorf("challenge: %w", err)
		}
		if err := json.Unmarshal([]byte(chBody), &ch); err != nil {
			return "", "", fmt.Errorf("challenge parse: %w", err)
		}
	}
	payload, err := solveAltcha(&ch)
	if err != nil {
		return "", "", err
	}
	_, _ = c.postRaw(managerBase+"/account/challenge/signup/solved/", payload, "text/plain",
		managerBase+"/account/signup/?next=%2F", csrf)

	pwBytes := make([]byte, 18)
	rand.Read(pwBytes)
	password = "R64!" + base64.RawURLEncoding.EncodeToString(pwBytes)
	uBytes := make([]byte, 5)
	rand.Read(uBytes)
	username = "oup" + hex.EncodeToString(uBytes)

	form := url.Values{
		"csrfmiddlewaretoken": {csrf},
		"bid_ls":              {bid},
		"ping_tried":          {"1"},
		"signup_reference":    {""},
		"email":               {email},
		"username":            {username},
		"password1":           {password},
		"password2":           {password},
		"altcha":              {payload},
	}
	resp, finalURL, err := c.postForm(managerBase+"/account/signup/", form,
		managerBase+"/account/signup/?next=%2F")
	if err != nil {
		return "", "", err
	}
	if !strings.Contains(finalURL, "confirm-email") {
		// re-rendered form means validation failure
		msg := "unknown"
		if m := regexp.MustCompile(`id="[^"]*_error"[^>]*>(.*?)</`).FindStringSubmatch(resp); m != nil {
			msg = strings.TrimSpace(regexp.MustCompile(`<[^>]+>`).ReplaceAllString(m[1], " "))
		}
		return "", "", fmt.Errorf("signup rejected: %s", msg)
	}
	return username, password, nil
}

func confirmEmail(c *client, confirmURL string) error {
	u := strings.Replace(confirmURL, "http://", "https://", 1)
	page, _, err := c.get(u)
	if err != nil {
		return err
	}
	csrf := inputVal(page, "csrfmiddlewaretoken")
	if csrf == "" {
		return errors.New("confirm: no csrf")
	}
	_, finalURL, err := c.postForm(u, url.Values{"csrfmiddlewaretoken": {csrf}}, u)
	if err != nil {
		return err
	}
	if !strings.Contains(finalURL, "login") && !strings.Contains(finalURL, "route64.org") {
		return fmt.Errorf("confirm: unexpected redirect %s", finalURL)
	}
	return nil
}

func login(c *client, username, password string) error {
	page, _, err := c.get(managerBase + "/account/login/")
	if err != nil {
		return err
	}
	csrf := inputVal(page, "csrfmiddlewaretoken")
	form := url.Values{
		"csrfmiddlewaretoken": {csrf},
		"bid_ls":              {""},
		"login":               {username},
		"password":            {password},
	}
	_, finalURL, err := c.postForm(managerBase+"/account/login/", form, managerBase+"/account/login/")
	if err != nil {
		return err
	}
	if strings.Contains(finalURL, "/account/login") {
		return errors.New("login failed")
	}
	return nil
}

func accountStillChecking(c *client) (bool, error) {
	page, _, err := c.get(managerBase + "/")
	if err != nil {
		return false, err
	}
	return strings.Contains(page, "being checked"), nil
}

func createTunnel(c *client, interfaceID, wgPub string) error {
	frag, _, err := c.get(managerBase + "/tunnels/add/form/?kind=tunnelbroker")
	if err != nil {
		return err
	}
	csrf := inputVal(frag, "csrfmiddlewaretoken")
	if csrf == "" {
		return errors.New("tunnel form: no csrf")
	}
	form := url.Values{
		"csrfmiddlewaretoken":  {csrf},
		"interface":            {interfaceID},
		"tunnel_type":          {"6"}, // wireguard4
		"remote_endpoint":      {""},
		"mtu":                  {""},
		"wg_server_afi":        {"ipv4"},
		"wg_key_mode":          {"own"},
		"wg_client_public_key": {wgPub},
	}
	resp, _, err := c.postForm(managerBase+"/tunnelbroker/add/", form, managerBase+"/tunnels/add/")
	if err != nil {
		return err
	}
	if strings.Contains(resp, "being checked") {
		return errPending
	}
	if strings.Contains(resp, `is-invalid`) || strings.Contains(resp, `_error`) {
		return errors.New("tunnel creation rejected (form error)")
	}
	return nil
}

var (
	endpointRe  = regexp.MustCompile(`Endpoint\s*=\s*([0-9a-zA-Z.\[\]:-]+:\d+)`)
	peerKeyRe   = regexp.MustCompile(`\[Peer\][^[]*?PublicKey\s*=\s*([A-Za-z0-9+/=]{44})`)
	ifaceAddrRe = regexp.MustCompile(`\[Interface\][^[]*?Address\s*=\s*([0-9a-fA-F:./]+)`)
	prefixRe    = regexp.MustCompile(`2[0-9a-fA-F]{3}:[0-9a-fA-F:]+/\d{1,3}`)
	tunnelURLRe = regexp.MustCompile(`href="(/tunnels?/[0-9]+/?[^"]*)"`)
)

func fetchResult(c *client) (*result, error) {
	list, _, err := c.get(managerBase + "/tunnels/")
	if err != nil {
		return nil, err
	}
	urls := tunnelURLRe.FindAllStringSubmatch(list, -1)
	if len(urls) == 0 {
		return nil, errors.New("no tunnels found")
	}
	res := &result{}
	for _, u := range urls {
		turl := managerBase + u[1]
		page, _, err := c.get(turl)
		if err != nil {
			continue
		}
		res.TunnelURL = turl
		if m := endpointRe.FindStringSubmatch(page); m != nil {
			res.Endpoint = m[1]
		}
		if m := peerKeyRe.FindStringSubmatch(page); m != nil {
			res.ServerPubKey = m[1]
		}
		if m := ifaceAddrRe.FindStringSubmatch(page); m != nil {
			res.ClientAddress = m[1]
		}
	}
	// routed prefixes live on /subnets/
	if sub, _, err := c.get(managerBase + "/subnets/"); err == nil {
		seen := map[string]bool{}
		for _, m := range prefixRe.FindAllString(sub, -1) {
			if !seen[m] {
				seen[m] = true
				res.RoutedPrefixes = append(res.RoutedPrefixes, m)
			}
		}
	}
	if res.Endpoint == "" || res.ServerPubKey == "" {
		return nil, errors.New("tunnel config incomplete on detail page")
	}
	return res, nil
}

// ---------- state ----------

func loadState(path string) *state {
	st := &state{}
	if b, err := os.ReadFile(path); err == nil {
		json.Unmarshal(b, st)
	}
	return st
}

func saveState(path string, st *state) {
	b, _ := json.MarshalIndent(st, "", "  ")
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, b, 0600); err == nil {
		os.Rename(tmp, path)
	}
}

func genWGKeys() (priv, pub string, err error) {
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return "", "", err
	}
	return base64.StdEncoding.EncodeToString(key.Bytes()),
		base64.StdEncoding.EncodeToString(key.PublicKey().Bytes()), nil
}

// printResult renders the stored result as shell-eval-able variables so the
// launchd helper needs no JSON parser (macOS ships no guaranteed python/jq).
func printResult(st *state, outPath string) error {
	out := outPath
	b, err := os.ReadFile(out)
	if err != nil {
		return fmt.Errorf("no result yet: %w", err)
	}
	var res result
	if err := json.Unmarshal(b, &res); err != nil {
		return err
	}
	shq := func(s string) string { return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'" }
	fmt.Printf("WG_PRIVATE_KEY=%s\n", shq(st.WGPrivateKey))
	fmt.Printf("WG_PUBLIC_KEY=%s\n", shq(st.WGPublicKey))
	fmt.Printf("SERVER_PUBKEY=%s\n", shq(res.ServerPubKey))
	fmt.Printf("ENDPOINT=%s\n", shq(res.Endpoint))
	fmt.Printf("CLIENT_ADDR=%s\n", shq(res.ClientAddress))
	fmt.Printf("TUNNEL_URL=%s\n", shq(res.TunnelURL))

	pool := ""
	if len(res.RoutedPrefixes) > 0 {
		pool = firstSlash64(res.RoutedPrefixes[0])
	}
	if pool == "" {
		pool = firstSlash64(res.ClientAddress)
	}
	fmt.Printf("POOL_PREFIX=%s\n", shq(pool))
	gw := ""
	if p, err := netip.ParsePrefix(res.ClientAddress); err == nil {
		base := p.Masked().Addr().As16()
		base[15] = 1
		gw = netip.AddrFrom16(base).String()
	}
	fmt.Printf("GATEWAY_V6=%s\n", shq(gw))
	return nil
}

// firstSlash64 normalizes any prefix of <= /64 to its first /64; anything
// longer than /64 is returned unchanged.
func firstSlash64(prefix string) string {
	p, err := netip.ParsePrefix(prefix)
	if err != nil {
		return ""
	}
	if p.Bits() <= 64 {
		return netip.PrefixFrom(p.Masked().Addr(), 64).Masked().String()
	}
	return p.String()
}

func fatalf(format string, args ...any) {
	fmt.Fprintf(os.Stderr, "route64-provision: "+format+"\n", args...)
	os.Exit(1)
}

func pendingf(format string, args ...any) {
	fmt.Fprintf(os.Stderr, "route64-provision: pending: "+format+"\n", args...)
	os.Exit(2)
}

func main() {
	var (
		statePath   = flag.String("state", "", "state file path (required)")
		outPath     = flag.String("out", "", "write result JSON here (default: <state>.result.json)")
		interfaceID = flag.String("interface", defaultInterfaceID, "Route64 PoP interface id")
		poll        = flag.Bool("wait", false, "keep retrying while the account review is pending")
		pollEvery   = flag.Duration("poll-every", 5*time.Minute, "review poll interval with -wait")
		pollMax     = flag.Duration("poll-max", 2*time.Hour, "give up waiting for review after this")
		print       = flag.Bool("print", false, "print stored result as shell variables and exit")
	)
	flag.Parse()
	if *statePath == "" {
		fatalf("-state is required")
	}
	out := *outPath
	if out == "" {
		out = *statePath + ".result.json"
	}
	st := loadState(*statePath)
	if *print {
		if err := printResult(st, out); err != nil {
			fatalf("%v", err)
		}
		return
	}
	if err := os.MkdirAll(filepath.Dir(*statePath), 0755); err != nil {
		fatalf("state dir: %v", err)
	}
	st.InterfaceID = *interfaceID

	deadline := time.Now().Add(*pollMax)
	for {
		err := provision(st)
		saveState(*statePath, st)
		switch {
		case err == nil:
			res, rerr := finalize(st)
			if rerr != nil {
				fatalf("finalize: %v", rerr)
			}
			b, _ := json.MarshalIndent(res, "", "  ")
			if err := os.WriteFile(out, b, 0600); err != nil {
				fatalf("write result: %v", err)
			}
			fmt.Println(string(b))
			return
		case errors.Is(err, errPending):
			if !*poll || time.Now().After(deadline) {
				pendingf("%v", err)
			}
			time.Sleep(*pollEvery)
		default:
			fatalf("%v", err)
		}
	}
}

func provision(st *state) error {
	if st.WGPrivateKey == "" {
		p, u, err := genWGKeys()
		if err != nil {
			return err
		}
		st.WGPrivateKey, st.WGPublicKey = p, u
	}

	if st.Email == "" {
		email, err := generateEmail()
		if err != nil {
			return fmt.Errorf("emailnator: %w", err)
		}
		st.Email = email
	}

	if st.Username == "" {
		c := newClient()
		un, pw, err := signup(c, st.Email)
		if err != nil {
			return err
		}
		st.Username, st.Password = un, pw
	}

	if !st.EmailConfirmed {
		confirmURL, un, err := waitForConfirmMail(st.Email)
		if err != nil {
			return fmt.Errorf("waiting for confirm mail: %w", err)
		}
		if st.Username == "" && un != "" {
			st.Username = un
		}
		if err := confirmEmail(newClient(), confirmURL); err != nil {
			return fmt.Errorf("confirm: %w", err)
		}
		st.EmailConfirmed = true
	}

	c := newClient()
	if err := login(c, st.Username, st.Password); err != nil {
		return err
	}

	checking, err := accountStillChecking(c)
	if err != nil {
		return err
	}
	if checking {
		return errors.Join(errPending, errors.New("new account under review"))
	}
	st.AccountChecked = true

	if !st.TunnelCreated {
		if err := createTunnel(c, st.InterfaceID, st.WGPublicKey); err != nil {
			return err
		}
		st.TunnelCreated = true
	}
	return nil
}

func finalize(st *state) (*result, error) {
	c := newClient()
	if err := login(c, st.Username, st.Password); err != nil {
		return nil, err
	}
	res, err := fetchResult(c)
	if err != nil {
		return nil, err
	}
	if res.TunnelURL != "" {
		st.TunnelURL = res.TunnelURL
	}
	return res, nil
}
