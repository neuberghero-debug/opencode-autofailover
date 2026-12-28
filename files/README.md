# OpenCode AutoFailover für macOS

Ein lokaler OpenAI-kompatibler Proxy für OpenCode. OpenCode zeigt immer auf
`http://127.0.0.1:8787/v1`; der Proxy wählt pro Request automatisch die nächste
funktionierende Provider-Route ("Lane"). Bei `429`, Quota-Fehlern, Auth-Fehlern,
Timeouts oder 5xx-Antworten wird die Lane kurz geparkt und der Request direkt über
die nächste Lane wiederholt. OpenCode muss dafür nicht neu gestartet werden.

Das ist ein legitimes Failover-Setup für eigene Provider und API-Keys. Es rotiert
keine IPs, Geräte-Identitäten oder Accounts und löscht keine clientseitigen
Sperren; es kann Limits eines einzelnen Anbieters nicht "unendlich" machen, nur
auf andere konfigurierte Kapazität ausweichen.

## Features

- fester lokaler Endpunkt für OpenCode
- automatisches Failover zwischen OpenAI-kompatiblen Providern
- Modell-Aliase wie `auto`, `auto-fast`, `auto-strong`
- pro Lane eigenes Upstream-Modell-Mapping
- Streaming-fähig
- Retry-/Quota-Erkennung über HTTP-Status und Fehlertext
- `Retry-After` und RateLimit-Reset-Header werden als Cooldown übernommen
- LaunchAgent mit `RunAtLoad` + `KeepAlive`
- Config und `secrets.env` werden ohne Dienst- oder OpenCode-Neustart neu geladen
- `/healthz`, `/status` und kleine CLI
- keine npm-Dependencies; Node.js >= 22.5 genügt

## Installation auf macOS

```bash
cd opencode-autofailover
export OPENROUTER_API_KEY='...'
export OPENAI_API_KEY='...'
export GEMINI_API_KEY='...'
./scripts/install-macos.sh
```

Der Installer:

1. kopiert den Dienst nach `~/Library/Application Support/opencode-autofailover`,
2. legt `~/.config/opencode-autofailover/config.jsonc` an,
3. schreibt vorhandene `*_API_KEY`-Umgebungsvariablen nach
   `~/.config/opencode-autofailover/secrets.env` (`chmod 600`),
4. trägt den Provider `autofailover` in
   `~/.config/opencode/opencode.jsonc` ein und setzt `autofailover/auto` als
   Standardmodell,
5. installiert und startet `~/Library/LaunchAgents/ai.opencode.autofailover.plist`.

Danach OpenCode normal starten und `autofailover/auto` benutzen. Wenn der
Installer den Default nicht ändern soll:

```bash
./scripts/install-macos.sh --no-default
```

## Konfiguration

Datei: `~/.config/opencode-autofailover/config.jsonc`

Jede Lane ist ein OpenAI-kompatibler Upstream. `models` mappt den OpenCode-Alias
auf das reale Provider-Modell:

```jsonc
{
  "id": "openrouter",
  "baseURL": "https://openrouter.ai/api/v1",
  "apiKeyEnv": "OPENROUTER_API_KEY",
  "models": {
    "auto": "openai/gpt-5.1-codex",
    "auto-fast": "openai/gpt-5-mini",
    "auto-strong": "anthropic/claude-sonnet-4.5"
  }
}
```

Secrets liegen in `~/.config/opencode-autofailover/secrets.env`:

```bash
OPENROUTER_API_KEY=...
OPENAI_API_KEY=...
GEMINI_API_KEY=...
OPENCODE_AUTOFAILOVER_KEY=local
```

Änderungen an `config.jsonc` oder `secrets.env` werden automatisch übernommen.
Ausnahme: `listen.port`/`listen.host` brauchen einen LaunchAgent-Neustart:

```bash
launchctl kickstart -k gui/$UID/ai.opencode.autofailover
```

## Betrieb

```bash
~/.local/bin/opencode-autofailover status
curl http://127.0.0.1:8787/healthz
tail -f "$HOME/Library/Application Support/opencode-autofailover/logs/stderr.log"
```

Der Request-Flow ist:

```text
OpenCode -> 127.0.0.1:8787/v1 -> Lane 1
                            -> Lane 2 bei 429/Quota/Timeout/5xx
                            -> Lane 3 ...
```

Der Proxy wiederholt nur, solange der Upstream noch keine erfolgreiche Antwort
gestreamt hat. Wenn alle Lanes fehlschlagen, kommt der letzte sinnvolle
Upstream-Fehler als `all_lanes_failed` zurück.

## OpenCode-Eintrag

Der Installer erzeugt ungefähr:

```jsonc
{
  "model": "autofailover/auto",
  "providers": {
    "autofailover": {
      "name": "Auto Failover",
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": {
        "baseURL": "http://127.0.0.1:8787/v1",
        "apiKey": "local",
        "headerTimeout": 600000,
        "chunkTimeout": false
      },
      "models": {
        "auto": { "name": "Automatic failover" }
      },
      "discovery": { "format": "openai" }
    }
  }
}
```

## Deinstallation

```bash
./scripts/uninstall-macos.sh
```

Das stoppt und entfernt nur den LaunchAgent. Config und installierte Dateien
bleiben erhalten und können manuell gelöscht werden.

## Lokale Entwicklung/Tests

```bash
npm run check
npm test
node src/server.mjs --config ~/.config/opencode-autofailover/config.jsonc
```
