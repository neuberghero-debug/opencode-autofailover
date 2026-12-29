package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestJSONCParsingAndInstall(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "opencode.jsonc")
	original := `{
  // existing settings stay in place
  "model": "anthropic/claude-sonnet-5-5",
  "provider": {
    "anthropic": {"name": "Anthropic",},
  },
  "compaction": {"auto": false,},
}
`
	if err := os.WriteFile(path, []byte(original), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := run("sk-test", 8080, defaultProvider, dir, true, false, nil); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var root map[string]any
	if err := json.Unmarshal(data, &root); err != nil {
		t.Fatal(err)
	}
	if root["model"] != "anthropic/claude-sonnet-5-5" {
		t.Fatalf("existing model was overwritten: %v", root["model"])
	}
	providers := root["provider"].(map[string]any)
	if _, ok := providers["anthropic"]; !ok {
		t.Fatal("existing provider missing")
	}
	managed := providers[defaultProvider].(map[string]any)
	options := managed["options"].(map[string]any)
	if options["baseURL"] != "http://127.0.0.1:8080/v1" || options["apiKey"] != "sk-test" {
		t.Fatalf("bad managed options: %#v", options)
	}
	backups, err := filepath.Glob(path + ".opencode-unlimited-proxy-backup-*")
	if err != nil || len(backups) != 1 {
		t.Fatalf("expected one backup, got %v err=%v", backups, err)
	}
}

func TestNewConfigGetsDefaultModelAndRemove(t *testing.T) {
	dir := t.TempDir()
	if err := run("sk-test", 18080, defaultProvider, dir, true, false, nil); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(filepath.Join(dir, "opencode.json"))
	if err != nil {
		t.Fatal(err)
	}
	var root map[string]any
	if err := json.Unmarshal(data, &root); err != nil {
		t.Fatal(err)
	}
	if root["model"] != defaultProvider+"/deepseek-v4.1-flash-free" {
		t.Fatalf("default model missing: %v", root["model"])
	}
	providers := root["providers"].(map[string]any)
	managed := providers[defaultProvider].(map[string]any)
	if managed["package"] != "@opencode/ai/providers/openai-compatible" {
		t.Fatalf("current OpenCode package missing: %#v", managed)
	}
	settings := managed["settings"].(map[string]any)
	if settings["baseURL"] != "http://127.0.0.1:18080/v1" || settings["apiKey"] != "sk-test" {
		t.Fatalf("current OpenCode settings wrong: %#v", settings)
	}
	discovery := managed["discovery"].(map[string]any)
	if discovery["format"] != "openai" {
		t.Fatalf("gateway discovery missing: %#v", discovery)
	}
	if err := run("", 18080, defaultProvider, dir, true, true, nil); err != nil {
		t.Fatal(err)
	}
	data, err = os.ReadFile(filepath.Join(dir, "opencode.json"))
	if err != nil {
		t.Fatal(err)
	}
	root = map[string]any{}
	if err := json.Unmarshal(data, &root); err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"providers", "provider"} {
		if _, exists := root[key]; exists {
			t.Fatalf("managed provider key %s was not removed", key)
		}
	}
	if _, exists := root["model"]; exists {
		t.Fatal("managed model was not removed")
	}
}

func TestRetiredModelIsRepairedFromLiveCatalog(t *testing.T) {
	dir := t.TempDir()
	if err := run("sk-test", 8080, defaultProvider, dir, true, false, nil); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "opencode.json")
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var root map[string]any
	if err := json.Unmarshal(data, &root); err != nil {
		t.Fatal(err)
	}
	root["model"] = defaultProvider + "/beam-free"
	raw, _ := json.Marshal(root)
	if err := os.WriteFile(path, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	live := []string{"iceman-free", "mimo-v2.6-flash-free"}
	if err := run("sk-test", 8080, defaultProvider, dir, true, false, live); err != nil {
		t.Fatal(err)
	}
	data, err = os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(data, &root); err != nil {
		t.Fatal(err)
	}
	want := defaultProvider + "/mimo-v2.6-flash-free"
	if root["model"] != want {
		t.Fatalf("retired model not repaired: got %v want %v", root["model"], want)
	}
	models := root["providers"].(map[string]any)[defaultProvider].(map[string]any)["models"].(map[string]any)
	if len(models) != 2 {
		t.Fatalf("provider models should mirror the live catalogue, got %v", models)
	}
}

func TestValidModelIsNotRepaired(t *testing.T) {
	dir := t.TempDir()
	if err := run("sk-test", 8080, defaultProvider, dir, true, false, nil); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "opencode.json")
	data, _ := os.ReadFile(path)
	var root map[string]any
	if err := json.Unmarshal(data, &root); err != nil {
		t.Fatal(err)
	}
	root["model"] = defaultProvider + "/iceman-free"
	raw, _ := json.Marshal(root)
	if err := os.WriteFile(path, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	live := []string{"iceman-free", "mimo-v2.6-flash-free"}
	if err := run("sk-test", 8080, defaultProvider, dir, true, false, live); err != nil {
		t.Fatal(err)
	}
	data, _ = os.ReadFile(path)
	if err := json.Unmarshal(data, &root); err != nil {
		t.Fatal(err)
	}
	if root["model"] != defaultProvider+"/iceman-free" {
		t.Fatalf("valid model must not be rewritten, got %v", root["model"])
	}
}

func TestPickDefaultModelPrefersFlash(t *testing.T) {
	if got := pickDefaultModel([]string{"aaa-free", "zzz-flash-free"}); got != "zzz-flash-free" {
		t.Fatalf("expected flash preference, got %v", got)
	}
	if got := pickDefaultModel([]string{"deepseek-v4.1-flash-free", "aaa-flash-free"}); got != "deepseek-v4.1-flash-free" {
		t.Fatalf("expected deepseek preference, got %v", got)
	}
	if got := pickDefaultModel(nil); got != "" {
		t.Fatalf("empty list must yield empty default, got %v", got)
	}
}
