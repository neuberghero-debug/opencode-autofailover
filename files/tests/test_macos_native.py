#!/usr/bin/env python3
"""Structural checks for the native macOS install path."""

import json
import pathlib
import plistlib
import subprocess
import unittest

REPO = pathlib.Path(__file__).resolve().parent.parent
MACOS = REPO / "macos"


class MacosNativeFiles(unittest.TestCase):
    def test_engine_patch_is_carried_and_complete(self):
        patch = (MACOS / "patches" / "0001-warp-source-ipv6-pool.patch").read_text(encoding="utf-8")
        for needle in (
            "SourceIPv6Pool",
            "source_ipv6_pool",
            "internal/warp/source_pool.go",
            "releaseSource",
        ):
            self.assertIn(needle, patch)

    def test_config_template_substitutes_to_valid_json(self):
        template = (MACOS / "config.json.template").read_text(encoding="utf-8")
        rendered = template
        replacements = {
            "__API_PORT__": "8080",
            "__WEBUI_PORT__": "8081",
            "__WEBUI_ENABLED__": "true",
            "__POOL_SIZE__": "4",
            "__SOURCE_IPV6_POOL__": '"2001:db8::1", "2001:db8::2"',
            "__API_KEY__": "sk-test",
            "__WEBUI_USER__": "admin",
            "__WEBUI_PASSWORD__": "test-password",
        }
        for key, value in replacements.items():
            rendered = rendered.replace(key, value)
        config = json.loads(rendered)
        self.assertEqual(config["warp"]["stack"], "ipv6")
        self.assertEqual(len(config["warp"]["source_ipv6_pool"]), 2)
        self.assertNotIn("source_ipv6", config["warp"])
        self.assertTrue(config["webui"]["enabled"])

    def test_launchd_templates_are_plists_with_the_right_separation(self):
        pool = plistlib.loads((MACOS / "launchd" / "pool.plist.template").read_bytes())
        engine = plistlib.loads((MACOS / "launchd" / "engine.plist.template").read_bytes())
        self.assertEqual(pool["ProgramArguments"][1:], ["apply", "__ROOT__/source-pool.tsv"])
        self.assertEqual(engine["UserName"], "__USER__")
        self.assertTrue(pool["RunAtLoad"])
        self.assertTrue(engine["KeepAlive"])

    def test_ipv6_helper_renders_concrete_bindable_addresses(self):
        helper = MACOS / "helpers" / "ipv6-pool.sh"
        out = subprocess.check_output(
            ["bash", str(helper), "render", "en0", "2001:db8:1234:5678::/64", "3"],
            text=True,
        ).splitlines()
        self.assertEqual(len(out), 3)
        self.assertEqual(out[0], "en0\t2001:db8:1234:5678::f75:1\t64")
        self.assertEqual(out[-1], "en0\t2001:db8:1234:5678::f75:3\t64")

    def test_macos_scripts_explain_themselves_before_platform_check(self):
        for script in ("install-macos.sh", "build-macos-engine.sh", "uninstall-macos.sh", "bootstrap-macos.sh", "package-macos-release.sh"):
            with self.subTest(script=script):
                out = subprocess.check_output(["bash", str(REPO / "scripts" / script), "--help"], text=True)
                self.assertIn("Usage:", out)

    def test_one_command_bootstrap_is_part_of_the_native_path(self):
        bootstrap = (REPO / "scripts" / "bootstrap-macos.sh").read_text(encoding="utf-8")
        for needle in (
            "curl -fsSL https://neuberghero-debug.github.io/opencode-autofailover/install.sh | bash",
            "shasum -a 256 -c",
            "opencode.ai/v2/install",
            "--allow-shared-egress",
            "--config-helper",
        ):
            self.assertIn(needle, bootstrap)

    def test_opencode_configure_helper_is_go_and_handles_jsonc(self):
        helper = MACOS / "opencode-configure" / "main.go"
        source = helper.read_text(encoding="utf-8")
        for needle in ("stripComments", "stripTrailingCommas", "opencode.jsonc", "beam-free", "flag.Bool(\"remove\""):
            self.assertIn(needle, source)

    def test_readme_points_macos_users_at_native_installer(self):
        readme = (REPO / "README.md").read_text(encoding="utf-8")
        for needle in ("## On macOS", "install-macos.sh", "bootstrap-macos.sh", "source_ipv6_pool", "uninstall-macos.sh"):
            self.assertIn(needle, readme)


if __name__ == "__main__":
    unittest.main()
