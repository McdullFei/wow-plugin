#!/usr/bin/env python3
"""CollectibleGuide 离线检查器。

本机没有独立 Lua 解释器时，使用 redis-server 内嵌的 Lua 5.1：
- 对插件源码做 loadstring 语法编译；
- 在受限沙箱中注入 loadfile/print/os/io，执行 tests/*.lua 的 mock 测试。

用法（在 collectible-guide/ 目录）：
    python3 tests/run_checks.py
    python3 tests/run_checks.py --static-only
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import socket
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADDON = ROOT / "CollectibleGuide"
TESTS = ROOT / "tests"
TOC = ADDON / "CollectibleGuide.toc"

FORBIDDEN = [
    ("自动化/使用物品", re.compile(r"\b(UseContainerItem|UseItemByName|UseItem)\b")),
    ("宏/自动化", re.compile(r"\b(RunMacro|EditMacro|AcceptQuest|CompleteQuest|SelectGossip)\b")),
    ("网络/通信", re.compile(r"\b(SendAddonMessage|C_ChatInfo\.SendAddonMessage)\b")),
    ("CVar/绑定/移动", re.compile(r"\b(SetCVar|SetBinding|MoveForward|JumpOrAscend|TargetUnit|CastSpell)")),
    ("文件/系统调用", re.compile(r"\b(io\.[a-z]+|os\.(execute|remove|rename))")),
    ("外部依赖/网络", re.compile(r"(require\s*\(\s*['\"]socket|https?://)")),
]


def fail(msg: str) -> None:
    print(f"FAIL: {msg}")


def static_checks() -> int:
    failures = 0
    if not ADDON.is_dir():
        fail(f"缺少插件目录：{ADDON}")
        return 1
    if not TOC.is_file():
        fail(f"缺少 TOC：{TOC}")
        return 1

    toc_text = TOC.read_text(encoding="utf-8")
    if "## Interface: 16001" not in toc_text:
        fail("TOC Interface 不是 16001")
        failures += 1
    if "## Version: 0.2.0" not in toc_text:
        fail("TOC Version 不是 0.2.0")
        failures += 1
    if "## X-License: GPL-3.0" not in toc_text:
        fail("TOC 缺少 X-License: GPL-3.0")
        failures += 1
    if "## SavedVariables: CollectibleGuideDB" not in toc_text:
        fail("TOC 缺少 SavedVariables: CollectibleGuideDB")
        failures += 1
    if "## SavedVariablesPerCharacter: CollectibleGuideCharDB" not in toc_text:
        fail("TOC 缺少 SavedVariablesPerCharacter: CollectibleGuideCharDB")
        failures += 1
    if "## Title: CollectibleGuide" not in toc_text:
        fail("TOC 缺少 Title: CollectibleGuide")
        failures += 1

    listed = []
    for line in toc_text.splitlines():
        line = line.strip()
        if line and not line.startswith("##") and line.lower().endswith(".lua"):
            listed.append(line)
    actual = sorted(p.name for p in ADDON.glob("*.lua"))
    if sorted(listed) != actual:
        fail(f"TOC 文件清单不一致：TOC={sorted(listed)} actual={actual}")
        failures += 1

    for path in sorted(ADDON.glob("*.lua")):
        raw = path.read_bytes()
        if b"\r\n" in raw:
            fail(f"{path.name} 含 CRLF")
            failures += 1
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError as exc:
            fail(f"{path.name} 不是 UTF-8：{exc}")
            failures += 1
            continue
        for label, pattern in FORBIDDEN:
            for match in pattern.finditer(text):
                line = text.count("\n", 0, match.start()) + 1
                fail(f"{path.name}:{line} 命中禁用模式（{label}）：{match.group(0)}")
                failures += 1

    core = ADDON / "Core.lua"
    if core.is_file():
        core_text = core.read_text(encoding="utf-8")
        if 'ns.version = "0.2.0"' not in core_text:
            fail("Core.lua 的 ns.version 不是 0.2.0")
            failures += 1
    else:
        fail("缺少 Core.lua")
        failures += 1

    # 简单的 API 安全模式：兼容层必须使用 pcall 包裹用户路点 API
    compat = ADDON / "Compat.lua"
    if compat.is_file():
        compat_text = compat.read_text(encoding="utf-8")
        for needle in ("C_Map.SetUserWaypoint", "C_Map.ClearUserWaypoint", "C_SuperTrack.SetSuperTrackedUserWaypoint"):
            if needle in compat_text and "pcall(" not in compat_text:
                fail(f"Compat.lua 使用 {needle} 但未见 pcall")
                failures += 1

    print(f"static checks: {len(actual)} lua files, {failures} failures")
    return failures


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


class RedisLua:
    def __init__(self) -> None:
        self.redis_server = shutil.which("redis-server")
        self.redis_cli = shutil.which("redis-cli")
        if not self.redis_server or not self.redis_cli:
            raise RuntimeError("需要 redis-server / redis-cli 才能运行 Lua 5.1 测试")
        self.port = free_port()
        self.proc = subprocess.Popen(
            [
                self.redis_server,
                "--port",
                str(self.port),
                "--save",
                "",
                "--appendonly",
                "no",
                "--bind",
                "127.0.0.1",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        deadline = time.time() + 5
        while time.time() < deadline:
            ping = subprocess.run(
                [self.redis_cli, "-p", str(self.port), "ping"],
                capture_output=True,
                text=True,
                encoding="utf-8",
            )
            if ping.returncode == 0 and "PONG" in ping.stdout:
                return
            time.sleep(0.05)
        self.close()
        raise RuntimeError("redis-server 启动超时")

    def close(self) -> None:
        try:
            subprocess.run(
                [self.redis_cli, "-p", str(self.port), "shutdown", "nosave"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                timeout=3,
            )
        except Exception:
            pass
        try:
            self.proc.wait(timeout=3)
        except Exception:
            self.proc.terminate()

    def eval(self, script: str, arg: str) -> str:
        proc = subprocess.run(
            [self.redis_cli, "-p", str(self.port), "--raw", "-x", "EVAL", script, "0"],
            input=arg,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
        )
        out = (proc.stdout or "").strip()
        err = (proc.stderr or "").strip()
        if proc.returncode != 0 or out.startswith("ERR "):
            raise RuntimeError(f"redis EVAL 失败：{distill(err or out)}")
        return out


def distill(text: str) -> str:
    text = text.replace("\n", " ")
    return text[:800]


def load_sources() -> dict[str, str]:
    sources = {}
    for path in sorted(ADDON.glob("*.lua")):
        sources[path.relative_to(ROOT).as_posix()] = path.read_text(encoding="utf-8")
    return sources


COMPILE_SCRIPT = r"""
local sources = cjson.decode(ARGV[1])
local errors = {}
for path, src in pairs(sources) do
    local chunk, err = loadstring(src, "@" .. path)
    if not chunk then
        errors[#errors + 1] = path .. ": " .. tostring(err)
    end
end
return cjson.encode(errors)
"""

TEST_SCRIPT = r"""
local sources = cjson.decode(ARGV[1])
local out = {}
local __exit = 0
local function __print(...)
    local n = select("#", ...)
    local parts = {}
    for i = 1, n do parts[i] = tostring((select(i, ...))) end
    out[#out + 1] = table.concat(parts, "\t")
end
local __io = { stderr = { write = function(_, s) out[#out + 1] = tostring(s) end } }
local __os = {
    exit = function(code) __exit = code or 0 end,
    time = function() return 1700000000 end,
}
local function __readsource(path)
    local src = sources[path]
    if not src then error("missing source: " .. tostring(path)) end
    return src
end
local function __compilesource(source, chunkname)
    local chunk, err = loadstring(source, chunkname)
    if not chunk then error(err) end
    return chunk
end
local function __loadfile(path)
    return __compilesource(__readsource(path), "@" .. path)
end
local print, io, os, loadfile, readsource, compilesource =
    __print, __io, __os, __loadfile, __readsource, __compilesource
local ok, err = pcall(function()
__TEST_SOURCE__
end)
return cjson.encode({
    exit = __exit,
    output = table.concat(out, "\n"),
    error = (not ok) and tostring(err) or nil,
})
"""


def compile_sources(redis: RedisLua, sources: dict[str, str]) -> int:
    raw = redis.eval(COMPILE_SCRIPT, json.dumps(sources, ensure_ascii=False))
    errors = json.loads(raw)
    if errors:
        for err in errors:
            fail(err)
        return len(errors)
    print(f"lua compile: {len(sources)} files, 0 failures")
    return 0


def run_test(redis: RedisLua, sources: dict[str, str], test_path: Path) -> int:
    test_source = test_path.read_text(encoding="utf-8")
    script = TEST_SCRIPT.replace("__TEST_SOURCE__", test_source)
    raw = redis.eval(script, json.dumps(sources, ensure_ascii=False))
    try:
        result = json.loads(raw)
    except json.JSONDecodeError as exc:
        fail(f"{test_path.name} 返回非 JSON：{exc}: {distill(raw)}")
        return 1
    output = result.get("output", "")
    if output:
        print(output)
    if result.get("error"):
        fail(f"{test_path.name} Lua 错误：{distill(result['error'])}")
        return 1
    exit_code = int(result.get("exit") or 0)
    if exit_code != 0:
        fail(f"{test_path.name} 退出码 {exit_code}")
        return 1
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--static-only", action="store_true")
    args = parser.parse_args()

    failures = static_checks()
    if args.static_only:
        return 1 if failures else 0

    test_files = sorted(TESTS.glob("test_*.lua"))
    if not test_files:
        fail("没有找到 tests/test_*.lua")
        return 1

    redis = RedisLua()
    try:
        sources = load_sources()
        compile_failures = compile_sources(redis, sources)
        failures += compile_failures
        if compile_failures:
            # 编译失败时不再执行测试，避免输出无意义的 missing source。
            return 1
        for test_path in test_files:
            print(f"--- {test_path.name} ---")
            failures += run_test(redis, sources, test_path)
    finally:
        redis.close()

    print(f"checks: {len(test_files)} test files, {failures} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
