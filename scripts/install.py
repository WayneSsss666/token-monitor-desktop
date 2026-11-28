"""Build and install the macOS companion using the official Token Monitor bundle."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
VENDOR = json.loads((ROOT / "vendor.json").read_text())
VERSION = (ROOT / "VERSION").read_text().strip()
PRODUCT = "Token Monitor Desktop Companion"
IDENTIFIER = "io.github.token-monitor-desktop.panel"
HOME = Path.home()
SUPPORT = HOME / "Library" / "Application Support" / PRODUCT
VENDOR_DATA = HOME / "Library" / "Application Support" / "Token Monitor"
APP = HOME / "Applications" / f"{PRODUCT}.app"
AGENTS = HOME / "Library" / "LaunchAgents"
DOMAIN = f"gui/{os.getuid()}"
JOBS = tuple(f"io.github.token-monitor-desktop.{name}" for name in ("feed", "collector", "panel"))


def run(*args, **options):
    return subprocess.run([str(a) for a in args], check=True, **options)


def metadata(app):
    return plistlib.loads((app / "Contents" / "Info.plist").read_bytes())


def check_vendor(app):
    if not app.is_dir():
        raise RuntimeError(f"找不到 Token Monitor：{app}")
    info = metadata(app)
    if info.get("CFBundleIdentifier") != "com.javis.tokenmonitor" or info.get("CFBundleShortVersionString") != VENDOR["version"]:
        raise RuntimeError(f"当前安装包适配 Token Monitor {VENDOR['version']}。请指定此版本的官方应用路径。")
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
    detail = run("/usr/bin/codesign", "-dv", "--verbose=4", app, capture_output=True, text=True)
    if f"TeamIdentifier={VENDOR['team']}" not in detail.stderr.splitlines():
        raise RuntimeError("Token Monitor 的开发团队签名不匹配。")
    binary = app / "Contents" / "MacOS" / info["CFBundleExecutable"]
    if not binary.is_file():
        raise RuntimeError("官方应用缺少可执行文件。")
    return binary


def digest(path):
    hasher = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def install_vendor(image, temp):
    arch = run("/usr/bin/uname", "-m", capture_output=True, text=True).stdout.strip()
    if arch not in VENDOR["assets"]:
        raise RuntimeError(f"不支持的 Mac 架构：{arch}")
    asset = VENDOR["assets"][arch]
    if image is None:
        bundled = ROOT / "vendor" / asset["name"]
        if bundled.is_file():
            image = bundled
        else:
            image = temp / asset["name"]
            url = f"https://github.com/Javis603/token-monitor/releases/download/v{VENDOR['version']}/{asset['name']}"
            print(f"下载官方安装镜像 {asset['name']}", flush=True)
            req = urllib.request.Request(url, headers={"User-Agent": "Token-Monitor-Desktop-Companion"})
            with urllib.request.urlopen(req, timeout=60) as response, image.open("wb") as f:
                shutil.copyfileobj(response, f)
    if digest(image) != asset["sha256"]:
        raise RuntimeError("官方安装镜像校验失败。请使用适合本机架构的安装包。")
    info = plistlib.loads(run("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-plist", image,
                              capture_output=True).stdout)
    entities = info["system-entities"]
    points = [e for e in entities if "mount-point" in e]
    dev = (points or entities)[0]["dev-entry"]
    try:
        mounted = next((Path(p["mount-point"]) / "Token Monitor.app" for p in points
                        if (Path(p["mount-point"]) / "Token Monitor.app").exists()), None)
        if mounted is None:
            raise RuntimeError("官方镜像中没有找到应用。")
        check_vendor(mounted)
        dst = HOME / "Applications" / "Token Monitor.app"
        dst.parent.mkdir(exist_ok=True)
        if dst.exists():
            raise RuntimeError(f"应用路径已被占用：{dst}")
        with tempfile.TemporaryDirectory(prefix=".token-monitor-", dir=dst.parent) as stage:
            copied = Path(stage) / dst.name
            run("/usr/bin/ditto", mounted, copied)
            check_vendor(copied)
            copied.rename(dst)
        return dst
    finally:
        run("/usr/bin/hdiutil", "detach", dev)


def build_panel(vendor, dst, architecture=None, signing_identity=None):
    compiler = run("/usr/bin/xcrun", "--find", "swiftc", capture_output=True, text=True).stdout.strip()
    contents = dst / "Contents"
    executable = contents / "MacOS" / "DesktopPanel"
    executable.parent.mkdir(parents=True)
    sources = sorted((ROOT / "panel").glob("*.swift"))
    sdk = run("/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-path", capture_output=True, text=True).stdout.strip()
    run(compiler, "-sdk", sdk, "-target", f"{architecture or platform.machine()}-apple-macosx14.0",
        "-swift-version", "5", "-parse-as-library", "-O", "-o", executable, *sources)
    info = {"CFBundleIdentifier": IDENTIFIER, "CFBundleName": PRODUCT, "CFBundleDisplayName": PRODUCT,
            "CFBundleShortVersionString": VERSION, "CFBundleVersion": "1", "CFBundleExecutable": executable.name,
            "CFBundlePackageType": "APPL", "CFBundleDevelopmentRegion": "en", "LSUIElement": True,
            "LSMinimumSystemVersion": "14.0"}
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    resources = contents / "Resources"
    resources.mkdir()
    vendor_resources = vendor / "Contents" / "PlugIns" / "TokenMonitorWidget.appex" / "Contents" / "Resources"
    shutil.copytree(vendor_resources / "icons", resources / "icons")
    for language in vendor_resources.glob("*.lproj"):
        shutil.copytree(language, resources / language.name)
    shutil.copy2(ROOT / "LICENSE", resources / "LICENSE")
    sign_application(dst, signing_identity)


def sign_application(app, identity=None):
    flags = ["--options", "runtime", "--timestamp"] if identity else []
    run("/usr/bin/codesign", "--force", *flags, "--sign", identity or "-", app)
    run("/usr/bin/codesign", "--verify", "--strict", app)


def private_file(path, data):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(data)


def launcher(label, arguments, env=None, keep_alive=False):
    job = {"Label": label, "ProgramArguments": [str(a) for a in arguments], "RunAtLoad": True}
    if env:
        job["EnvironmentVariables"] = env
    if keep_alive:
        job.update(KeepAlive=True, ThrottleInterval=15)
    file = AGENTS / f"{label}.plist"
    private_file(file, plistlib.dumps(job))
    return file


def pids(executable):
    pattern = "^" + re.escape(str(executable)) + "$"
    return subprocess.run(["/usr/bin/pgrep", "-f", pattern], capture_output=True, text=True).stdout.split()


def stop(executable):
    for pid in pids(executable):
        run("/bin/kill", "-TERM", pid)
    for _ in range(50):
        if not pids(executable):
            return
        time.sleep(.1)
    raise RuntimeError("应用未在预期时间内退出。")


def wait_settings(vendor):
    settings = VENDOR_DATA / "settings.json"
    if settings.is_file():
        return
    run("/usr/bin/open", "-g", vendor)
    for _ in range(100):
        if settings.is_file():
            return
        time.sleep(.25)
    raise RuntimeError("Token Monitor 尚未完成首次启动。请正常打开官方应用后再运行安装器。")


def configure(binary, action, env):
    run(binary, SUPPORT / "agent" / "configure.cjs", action, env={**os.environ, **env})


def install(vendor, binary, built):
    if SUPPORT.exists() or APP.exists() or any((AGENTS / f"{name}.plist").exists() for name in JOBS):
        raise RuntimeError("检测到同名面板或后台配置。请先用本项目安装器卸载旧版。")
    wait_settings(vendor)
    settings = json.loads((VENDOR_DATA / "settings.json").read_text())
    if settings.get("hubMode", "local") != "local" or settings.get("hubUrl"):
        raise RuntimeError("Token Monitor 已连接其他同步端。请先在原软件中切回本机模式。")
    pidfile = VENDOR_DATA / "agent.pid"
    if pidfile.exists():
        raise RuntimeError("Token Monitor 已有后台采集器，请先停用旧采集器。")
    APP.parent.mkdir(exist_ok=True)
    AGENTS.mkdir(exist_ok=True)
    SUPPORT.mkdir(mode=0o700)
    registered = []
    made = []
    env = {"ELECTRON_RUN_AS_NODE": "1", "TM_VENDOR_APP": str(vendor),
           "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
           "TOKEN_MONITOR_SHARED_DIR": str(VENDOR_DATA), "TM_DESKTOP_HOME": str(SUPPORT)}
    try:
        shutil.copytree(ROOT / "agent", SUPPORT / "agent")
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        private_file(SUPPORT / "feed-config.json", json.dumps({
            "host": "127.0.0.1", "port": port, "secret": secrets.token_hex(32),
            "presentation": {"currencyCode": "USD", "currencyRate": 1, "locale": "auto"}
        }).encode())
        private_file(SUPPORT / "placement.json", json.dumps({
            "left": 16, "top": 16, "width": 344, "alignWithAirStats": True, "vendorAppPath": str(vendor)
        }).encode())
        stop(binary)
        configure(binary, "connect", env)
        shutil.move(str(built), APP)
        for label, command, persistent in zip(JOBS, (
            [binary, SUPPORT / "agent" / "feed.cjs"],
            [binary, SUPPORT / "agent" / "launch.cjs"],
            ["/usr/bin/open", "-g", APP]
        ), (True, True, False)):
            file = launcher(label, command, env if persistent else None, persistent)
            made.append(file)
            run("/bin/launchctl", "bootstrap", DOMAIN, file)
            registered.append(label)
    except BaseException:
        for label in reversed(registered):
            subprocess.run(["/bin/launchctl", "bootout", f"{DOMAIN}/{label}"], capture_output=True)
        for file in made:
            file.unlink(missing_ok=True)
        if (SUPPORT / "previous-settings.json").exists():
            configure(binary, "restore", env)
        if APP.exists() and metadata(APP).get("CFBundleIdentifier") == IDENTIFIER:
            stop(APP / "Contents" / "MacOS" / "DesktopPanel")
            shutil.rmtree(APP)
        shutil.rmtree(SUPPORT)
        raise
    print(f"已安装 {APP}。订阅登录与账户设置可在 Token Monitor 中管理。")


def uninstall():
    if not SUPPORT.is_dir() or not (SUPPORT / "previous-settings.json").is_file():
        raise RuntimeError("没有找到本项目安装记录。")
    pos = json.loads((SUPPORT / "placement.json").read_text())
    vendor = Path(pos["vendorAppPath"])
    binary = check_vendor(vendor)
    for label in reversed(JOBS):
        subprocess.run(["/bin/launchctl", "bootout", f"{DOMAIN}/{label}"], capture_output=True)
        (AGENTS / f"{label}.plist").unlink(missing_ok=True)
    stop(binary)
    configure(binary, "restore", {"ELECTRON_RUN_AS_NODE": "1", "TM_VENDOR_APP": str(vendor),
                                 "TOKEN_MONITOR_SHARED_DIR": str(VENDOR_DATA), "TM_DESKTOP_HOME": str(SUPPORT)})
    if APP.exists() and metadata(APP).get("CFBundleIdentifier") == IDENTIFIER:
        stop(APP / "Contents" / "MacOS" / "DesktopPanel")
        shutil.rmtree(APP)
    backup = SUPPORT.with_name(f"{SUPPORT.name} Backup {time.time_ns()}")
    SUPPORT.rename(backup)
    print(f"后台任务已移除。此项目的本机历史与恢复记录保存在 {backup}")


def main():
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--build-only", metavar="APP", type=Path)
    mode.add_argument("--uninstall", action="store_true")
    parser.add_argument("--token-monitor-app", type=Path)
    parser.add_argument("--dmg", type=Path)
    args = parser.parse_args()
    if platform.system() != "Darwin" or int(platform.mac_ver()[0].split(".")[0]) < 14:
        raise RuntimeError("需要 macOS 14 或更新版本。")
    if args.uninstall:
        uninstall()
        return
    with tempfile.TemporaryDirectory(prefix="token-monitor-companion-") as temporary:
        temp = Path(temporary)
        vendor = args.token_monitor_app
        if vendor is None:
            vendor = next((p for p in (Path("/Applications/Token Monitor.app"),
                       HOME / "Applications" / "Token Monitor.app") if p.is_dir()), None)
        vendor = vendor.expanduser().resolve() if vendor is not None else install_vendor(args.dmg, temp)
        binary = check_vendor(vendor)
        built = temp / f"{PRODUCT}.app"
        build_panel(vendor, built)
        if args.build_only:
            out = args.build_only.expanduser().resolve()
            if out.exists():
                raise RuntimeError(f"输出路径已存在：{out}")
            shutil.move(str(built), out)
            print(out)
        else:
            install(vendor, binary, built)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, subprocess.CalledProcessError) as e:
        print(f"安装器：{e}", file=sys.stderr)
        sys.exit(1)
