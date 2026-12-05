"""Tests for the checker and the root part. Run: python3 -m unittest discover -s tests

Everything runs against a temporary home folder; nothing on the machine is read or changed
except the Python standard library.
"""
import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
TMP = tempfile.mkdtemp(prefix="hk-test-")
os.environ.update({"HOME": TMP, "XDG_STATE_HOME": f"{TMP}/state", "XDG_CONFIG_HOME": f"{TMP}/config",
                   "XDG_CACHE_HOME": f"{TMP}/cache", "HOUSEKEEPING_QUIET": "1"})


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(name, loader))
    loader.exec_module(module)
    return module


hk = load("hk", ROOT / "bin/omarchy-housekeeping")
root = load("hkroot", ROOT / "system/omarchy-housekeeping-root")


class CacheSafety(unittest.TestCase):
    def setUp(self):
        hk.CACHE_HOME.mkdir(parents=True, exist_ok=True)

    def test_real_folder_is_allowed(self):
        (hk.CACHE_HOME / "app").mkdir(exist_ok=True)
        self.assertEqual(hk.safe_cache_dir("app"), hk.CACHE_HOME / "app")

    def test_escapes_are_refused(self):
        for name in ("", ".", "..", "../config", "a/b", "x\0y"):
            self.assertIsNone(hk.safe_cache_dir(name), name)

    def test_link_out_of_the_cache_is_refused(self):
        outside = Path(TMP) / "precious"
        outside.mkdir(exist_ok=True)
        link = hk.CACHE_HOME / "sneaky"
        if not link.is_symlink():
            link.symlink_to(outside)
        self.assertIsNone(hk.safe_cache_dir("sneaky"))


class CleanList(unittest.TestCase):
    def test_defaults(self):
        cfg = dict(hk.DEFAULTS)
        cache = hk.CACHE_HOME / "big"
        cache.mkdir(parents=True, exist_ok=True)
        part = Path(TMP) / "Downloads" / "film.part"
        part.parent.mkdir(exist_ok=True)
        part.write_bytes(b"x")
        leftover = Path(TMP) / "varlib-app"
        leftover.mkdir(exist_ok=True)
        hourly = {"cache": {str(cache): 500 * hk.MB}, "reclaim_extra": {"pkg_cache": 400 * hk.MB, "orphans": 2}}
        daily = {"partial": [{"what": "Unfinished download: film.part", "path": str(part), "size": 300 * hk.MB}]}
        scan = {"orphan_dirs": [{"name": "app", "path": str(leftover), "size": 2 * hk.GB}]}
        items = {x["key"].split(":")[0]: x for x in hk.clean_list(cfg, hourly, daily, scan)}
        self.assertTrue(items["cache"]["pick"])
        self.assertTrue(items["pkg"]["pick"])
        self.assertFalse(items["partial"]["pick"], "unfinished downloads start unticked")
        self.assertFalse(items["orphans"]["pick"])
        self.assertIsNone(items["dir"]["pick"], "leftover folders are report only")

    def test_gone_items_are_not_listed(self):
        cfg = dict(hk.DEFAULTS)
        hourly = {"cache": {str(hk.CACHE_HOME / "gone"): 900 * hk.MB}}
        self.assertEqual(hk.clean_list(cfg, hourly, {}, {}), [])


class HomeFolder(unittest.TestCase):
    def test_new_top_level_entry_is_reported_once_seen(self):
        hk.STATE.mkdir(parents=True, exist_ok=True)
        for name in ("home-seen.json", "home-new.json"):
            (hk.STATE / name).unlink(missing_ok=True)
        self.assertEqual(hk.check_home(), [])  # first run only remembers
        new = Path(TMP) / ".newtool"
        new.mkdir()
        try:
            titles = [f["title"] for f in hk.check_home()]
            self.assertIn("New in your home folder: ~/.newtool", titles)
        finally:
            new.rmdir()
        self.assertEqual(hk.check_home(), [], "gone once removed")


class Actions(unittest.TestCase):
    def test_negative_index_is_refused(self):
        hk.STATE.mkdir(parents=True, exist_ok=True)
        report = {"findings": [{"id": "x@1", "key": "x", "actions": [{"kind": "open", "target": "busy"}]}]}
        (hk.STATE / "report.json").write_text(json.dumps(report))
        with self.assertRaises(SystemExit):
            hk.act("x@1", -1)


class Ufw(unittest.TestCase):
    def test_rules_are_merged_and_outbound_skipped(self):
        status = "\n".join([
            "Status: active", "",
            "To                         Action      From",
            "--                         ------      ----",
            "22/tcp                     ALLOW IN    192.168.1.0/24             # ssh",
            "8096                       ALLOW IN    Anywhere",
            "6000:6010/udp              LIMIT IN    Anywhere",
            "53                         ALLOW OUT   Anywhere",
            "22/tcp (v6)                ALLOW IN    Anywhere (v6)              # ssh",
        ])
        with mock.patch.object(root.subprocess, "run",
                               return_value=subprocess.CompletedProcess([], 0, stdout=status)):
            rules = root.ufw_rules()
        self.assertEqual([(r["lo"], r["hi"]) for r in rules], [(22, 22), (6000, 6010), (8096, 8096)])
        self.assertEqual(rules[0]["comment"], "ssh")
        self.assertEqual(sorted(rules[2]["protos"]), ["tcp", "udp"])



class NoAccounting(unittest.TestCase):
    """The public system part must never switch the machine-wide process accounting."""

    def test_accounting_is_off_and_never_switched(self):
        self.assertFalse(root.ACCOUNTING)
        tmp = Path(tempfile.mkdtemp(prefix="hk-acct-"))
        with mock.patch.object(root, "LIB", tmp), mock.patch.object(root, "acct") as switch, \
                mock.patch.object(root, "save_json") as save, mock.patch.object(root, "ufw_rules", return_value=[]), \
                mock.patch.object(root, "inventory") as inv:
            root.accounting()
            root.usage()
        switch.assert_not_called()
        self.assertNotIn("usage.json", [c.args[0].name for c in save.call_args_list])
        inv.assert_called_once()

    def test_unused_programs_count_from_the_first_check(self):
        hk.STATE.mkdir(parents=True, exist_ok=True)
        (hk.STATE / "usage-since.json").unlink(missing_ok=True)
        result = hk.check_usage(dict(hk.DEFAULTS))
        self.assertEqual(result["tracked_days"], 0.0)
        self.assertFalse(result["accounting"])


if __name__ == "__main__":
    sys.exit(unittest.main())
