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



class ForeignAccounting(unittest.TestCase):
    """When the acct package runs process accounting, the system part must not take it over."""

    def record(self, comm, btime):
        values = [0, 3, 0, 1000, 1000, 0, 0, 0, btime, 0.0] + [0] * 8 + [comm.encode()]
        return root.RECORD.pack(*values)

    def test_reads_the_other_log_and_never_switches_accounting(self):
        tmp = Path(tempfile.mkdtemp(prefix="hk-acct-"))
        log = tmp / "pacct"
        log.write_bytes(self.record("vim", 1_800_000_000) + self.record("htop", 1_800_000_100))
        with mock.patch.object(root, "LIB", tmp / "lib"), mock.patch.object(root, "OWNER", tmp / "lib/owner"), \
                mock.patch.object(root, "FOREIGN_LOG", log), \
                mock.patch.object(root, "foreign_accounting", return_value="acct.service"), \
                mock.patch.object(root, "acct") as switch, mock.patch.object(root, "save_json") as save, \
                mock.patch.object(root, "ufw_rules", return_value=[]), mock.patch.object(root, "inventory"):
            (tmp / "lib").mkdir()
            root.accounting()
            root.usage()
            first = save.call_args_list[0].args[1]
            self.assertEqual(sorted(first["seen"]), ["htop", "vim"])
            self.assertEqual(first["accounting_by"], "acct.service")
            switch.assert_not_called()
            self.assertFalse((tmp / "lib/owner").exists())
            with open(log, "ab") as f:
                f.write(self.record("nano", 1_800_000_200))
            with mock.patch.object(root, "load_json", return_value=first):
                root.usage()
            second = [c.args[1] for c in save.call_args_list if c.args[0].name == "usage.json"][-1]
            self.assertEqual(second["last_records"], 1, "only the new record is read")


if __name__ == "__main__":
    sys.exit(unittest.main())
