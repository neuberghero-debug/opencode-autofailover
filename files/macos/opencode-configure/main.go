package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

const (
	defaultProvider = "opencode-unlimited-proxy"
	catalogURL      = "https://opencode.ai/zen/v1/models"
)

// fallbackModelNames is the static snapshot of the anonymous free tier, used
// only when the live catalogue cannot be reached. Upstream retires and adds
// free models without notice, so the live catalogue is always preferred.
var fallbackModelNames = []string{
	"deepseek-v4.1-flash-free",
	"flint-v1.1-free",
	"hy4-flash-free",
	"iceman-free",
	"mimo-v2.6-flash-free",
	"muse-ember-1.1-free",
	"nemotron-3.5-lightning-free",
	"nemotron-3.5-super-vl-free",
}

// fetchFreeModels asks the public OpenCode Zen catalogue which anonymous free
// models exist right now. A nil result means the catalogue is unreachable and
// callers must fall back to the static snapshot without repairing anything.
func fetchFreeModels() []string {
	client := &http.Client{Timeout: 8 * time.Second}
	resp, err := client.Get(catalogURL)
	if err != nil {
		return nil
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil
	}
	var listing struct {
		Data []struct {
			ID   string `json:"id"`
			Type string `json:"type"`
		} `json:"data"`
	}
	if err := json.Unmarshal(body, &listing); err != nil {
		return nil
	}
	var free []string
	for _, entry := range listing.Data {
		// Decision models (jev-*. systemone-only) exist in the catalogue but can
		// never be served by the gateway's chat endpoints, so advertising them
		// to OpenCode would only produce protocol errors.
		if strings.HasSuffix(entry.ID, "-free") && entry.Type != "decision" {
			free = append(free, entry.ID)
		}
	}
	if len(free) == 0 {
		return nil
	}
	sort.Strings(free)
	return free
}

// pickDefaultModel prefers a fast flash-tier chat model, then any flash model,
// then the first entry alphabetically.
func pickDefaultModel(models []string) string {
	if len(models) == 0 {
		return ""
	}
	for _, want := range []string{"deepseek-v4.1-flash-free", "mimo-v2.6-flash-free"} {
		for _, m := range models {
			if m == want {
				return m
			}
		}
	}
	for _, m := range models {
		if strings.Contains(m, "flash") {
			return m
		}
	}
	return models[0]
}

func main() {
	var (
		apiKey      = flag.String("api-key", "", "API key for the local gateway")
		port        = flag.Int("port", 8080, "local API port")
		provider    = flag.String("provider", defaultProvider, "provider id to write")
		defaultOnly = flag.Bool("default-only", true, "only set model when the config has none")
		configHome  = flag.String("config-home", "", "OpenCode config directory (default: ~/.config/opencode)")
		remove      = flag.Bool("remove", false, "remove the managed provider instead of installing it")
	)
	flag.Parse()

	if *port < 1 || *port > 65535 {
		fatalf("port must be 1-65535")
	}
	if !*remove && *apiKey == "" {
		fatalf("-api-key is required")
	}
	live := fetchFreeModels()
	if err := run(*apiKey, *port, *provider, *configHome, *defaultOnly, *remove, live); err != nil {
		fatalf("%v", err)
	}
}

func fatalf(format string, args ...any) {
	fmt.Fprintf(os.Stderr, "opencode-configure: "+format+"\n", args...)
	os.Exit(1)
}

func run(apiKey string, port int, providerID, configHome string, defaultOnly, remove bool, liveModels []string) error {
	if configHome == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return err
		}
		configHome = filepath.Join(home, ".config", "opencode")
	}
	path, existed, err := configPath(configHome)
	if err != nil {
		return err
	}

	root := map[string]any{}
	if existed {
		raw, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		if len(bytes.TrimSpace(raw)) != 0 {
			parsed, err := parseJSONC(raw)
			if err != nil {
				return fmt.Errorf("could not parse %s: %w", path, err)
			}
			object, ok := parsed.(map[string]any)
			if !ok {
				return fmt.Errorf("%s does not contain a JSON object", path)
			}
			root = object
		}
	}

	if remove {
		removeProvider(root, providerID)
	} else {
		installProvider(root, providerID, apiKey, port, defaultOnly, liveModels)
	}

	if err := os.MkdirAll(configHome, 0o700); err != nil {
		return err
	}
	var backup string
	if existed {
		backup = path + ".opencode-unlimited-proxy-backup-" + time.Now().Format("20060102-150405")
		if err := copyFile(path, backup, 0o600); err != nil {
			return err
		}
	}
	if err := writeConfigAtomic(path, root); err != nil {
		return err
	}

	if remove {
		fmt.Printf("Removed provider %s from %s\n", providerID, path)
	} else {
		fmt.Printf("Configured provider %s in %s\n", providerID, path)
	}
	if backup != "" {
		fmt.Printf("Backup: %s\n", backup)
	}
	return nil
}

func configPath(configHome string) (path string, existed bool, err error) {
	for _, name := range []string{"opencode.jsonc", "opencode.json", "config.json"} {
		candidate := filepath.Join(configHome, name)
		if _, statErr := os.Stat(candidate); statErr == nil {
			return candidate, true, nil
		} else if !errors.Is(statErr, fs.ErrNotExist) {
			return "", false, statErr
		}
	}
	return filepath.Join(configHome, "opencode.json"), false, nil
}

func installProvider(root map[string]any, providerID, apiKey string, port int, defaultOnly bool, liveModels []string) {
	if _, ok := root["$schema"]; !ok {
		root["$schema"] = "https://opencode.ai/config.json"
	}
	key := providerConfigKey(root)
	providers := objectAt(root, key)

	names := liveModels
	if len(names) == 0 {
		names = fallbackModelNames
	}
	defaultModel := pickDefaultModel(names)
	models := map[string]any{}
	for _, name := range names {
		models[name] = map[string]any{}
	}
	baseURL := fmt.Sprintf("http://127.0.0.1:%d/v1", port)
	if key == "providers" {
		providers[providerID] = map[string]any{
			"package": "@opencode/ai/providers/openai-compatible",
			"name":    providerID,
			"settings": map[string]any{
				"baseURL": baseURL,
				"apiKey":  apiKey,
			},
			"discovery": map[string]any{"format": "openai"},
			"models":    models,
		}
	} else {
		providers[providerID] = map[string]any{
			"npm":  "@ai-sdk/openai-compatible",
			"name": providerID,
			"options": map[string]any{
				"baseURL": baseURL,
				"apiKey":  apiKey,
			},
			"models": models,
		}
	}
	root[key] = providers

	if _, exists := root["model"]; !exists || !defaultOnly {
		root["model"] = providerID + "/" + defaultModel
	} else if current, ok := root["model"].(string); ok && strings.HasPrefix(current, providerID+"/") {
		// Repair a retired default: upstream renames free models without
		// notice, and a stale name fails every session with a protocol error.
		// Only the live catalogue is authoritative enough to repair against;
		// when it is unreachable the config is left untouched.
		name := strings.TrimPrefix(current, providerID+"/")
		if len(liveModels) > 0 && !containsString(liveModels, name) {
			root["model"] = providerID + "/" + defaultModel
			fmt.Printf("Default model %q is retired upstream; switched to %q\n", name, defaultModel)
		}
	}
}

func containsString(list []string, want string) bool {
	for _, item := range list {
		if item == want {
			return true
		}
	}
	return false
}

func providerConfigKey(root map[string]any) string {
	if _, ok := root["providers"].(map[string]any); ok {
		return "providers"
	}
	if _, ok := root["provider"].(map[string]any); ok {
		return "provider"
	}
	return "providers"
}

func removeProvider(root map[string]any, providerID string) {
	for _, key := range []string{"providers", "provider"} {
		if providers, ok := root[key].(map[string]any); ok {
			delete(providers, providerID)
			if len(providers) == 0 {
				delete(root, key)
			} else {
				root[key] = providers
			}
		}
	}
	if model, ok := root["model"].(string); ok && strings.HasPrefix(model, providerID+"/") {
		delete(root, "model")
	}
}

func objectAt(root map[string]any, key string) map[string]any {
	if existing, ok := root[key].(map[string]any); ok {
		return existing
	}
	return map[string]any{}
}

func copyFile(src, dst string, mode fs.FileMode) error {
	data, err := os.ReadFile(src)
	if err != nil {
		return err
	}
	return os.WriteFile(dst, data, mode)
}

func writeConfigAtomic(path string, root map[string]any) error {
	data, err := json.MarshalIndent(root, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	tmp := filepath.Join(filepath.Dir(path), "."+filepath.Base(path)+".tmp")
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func parseJSONC(raw []byte) (any, error) {
	withoutComments := stripComments(raw)
	withoutTrailingCommas := stripTrailingCommas(withoutComments)
	decoder := json.NewDecoder(bytes.NewReader(withoutTrailingCommas))
	decoder.UseNumber()
	var value any
	if err := decoder.Decode(&value); err != nil {
		return nil, err
	}
	if decoder.More() {
		return nil, errors.New("trailing data after JSON object")
	}
	return value, nil
}

func stripComments(src []byte) []byte {
	out := make([]byte, 0, len(src))
	inString := false
	escaped := false
	lineComment := false
	blockComment := false

	for i := 0; i < len(src); i++ {
		c := src[i]
		if lineComment {
			if c == '\n' || c == '\r' {
				lineComment = false
				out = append(out, c)
			}
			continue
		}
		if blockComment {
			if c == '*' && i+1 < len(src) && src[i+1] == '/' {
				blockComment = false
				i++
				continue
			}
			if c == '\n' || c == '\r' {
				out = append(out, c)
			}
			continue
		}
		if inString {
			out = append(out, c)
			if escaped {
				escaped = false
			} else if c == '\\' {
				escaped = true
			} else if c == '"' {
				inString = false
			}
			continue
		}
		if c == '"' {
			inString = true
			out = append(out, c)
			continue
		}
		if c == '/' && i+1 < len(src) {
			switch src[i+1] {
			case '/':
				lineComment = true
				i++
				continue
			case '*':
				blockComment = true
				i++
				continue
			}
		}
		out = append(out, c)
	}
	return out
}

func stripTrailingCommas(src []byte) []byte {
	out := make([]byte, 0, len(src))
	inString := false
	escaped := false

	for i := 0; i < len(src); i++ {
		c := src[i]
		if inString {
			out = append(out, c)
			if escaped {
				escaped = false
			} else if c == '\\' {
				escaped = true
			} else if c == '"' {
				inString = false
			}
			continue
		}
		if c == '"' {
			inString = true
			out = append(out, c)
			continue
		}
		if c == ',' {
			j := i + 1
			for j < len(src) && (src[j] == ' ' || src[j] == '\t' || src[j] == '\r' || src[j] == '\n') {
				j++
			}
			if j < len(src) && (src[j] == '}' || src[j] == ']') {
				continue
			}
		}
		out = append(out, c)
	}
	return out
}
