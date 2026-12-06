#!/usr/bin/env python3
"""Package a checked Mobile.app for the local iOS simulator."""
import argparse
import ctypes
import os
from pathlib import Path
import platform
import plistlib
import re
import subprocess
import sys
import tempfile


def publish(staged, output, identifier):
    if not output.exists():
        staged.rename(output)
        return
    if output.is_symlink() or not (output / "Info.plist").is_file():
        raise ValueError(f"{output} is not a Soma simulator bundle")
    with (output / "Info.plist").open("rb") as f:
        previous = plistlib.load(f)
    if previous.get("SomaMobileTarget") != "simulator" or previous.get("CFBundleIdentifier") != identifier:
        raise ValueError(f"{output} belongs to a different application")
    # On Darwin, exchange directories on the same volume in one operation.
    swap = ctypes.CDLL(None, use_errno=True).renamex_np
    if swap(os.fsencode(staged), os.fsencode(output), 2) != 0:
        errno = ctypes.get_errno()
        raise OSError(errno, os.strerror(errno), str(output))


def main():
    parser = argparse.ArgumentParser(prog="soma ios", description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--bundle-id", help="reverse-DNS application identifier")
    parser.add_argument("--output", type=Path, help="destination .app (default: beside source)")
    args = parser.parse_args(sys.argv[2:])
    compiler = sys.argv[1]
    source = args.source.resolve(strict=True)
    output = (args.output or source.with_suffix(".app")).absolute()
    if source.suffix != ".soma" or output.suffix != ".app":
        parser.error("expected a .soma source and a .app destination")
    identifier = args.bundle_id or "org.soma." + source.stem.replace("_", "-")
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", identifier):
        parser.error("supply a valid --bundle-id")
    arch = platform.machine()
    if sys.platform != "darwin" or arch not in ("arm64", "x86_64"):
        parser.error("this target requires macOS with Xcode and an iOS Simulator SDK")
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".soma-ios-", dir=output.parent) as tmp:
        work = Path(tmp)
        subprocess.run([compiler, "build", str(source), "-o", str(work / source.with_suffix(".vo").name)], check=True)
        swift = work / source.with_suffix(".swift").name
        if not swift.is_file():
            raise ValueError("define main as a Mobile.app, Mobile.text_app, or Mobile.live_app in the application source")
        bundle = work / output.name
        bundle.mkdir()
        with (bundle / "Info.plist").open("wb") as f:
            plistlib.dump(dict(CFBundleExecutable="SomaApp", CFBundleIdentifier=identifier,
                               CFBundleName=source.stem, CFBundlePackageType="APPL",
                               CFBundleVersion="1", CFBundleShortVersionString="1.0",
                               CFBundleSupportedPlatforms=["iPhoneSimulator"], UIDeviceFamily=[1, 2],
                               MinimumOSVersion="17.0", LSRequiresIPhoneOS=True,
                               UILaunchScreen={}, SomaMobileTarget="simulator"), f)
        subprocess.run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-parse-as-library",
                        "-target", arch + "-apple-ios17.0-simulator", "-sdk", sdk,
                        "-O", str(swift), "-o", str(bundle / "SomaApp")], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", str(bundle)], check=True)
        publish(bundle, output, identifier)
    print(output)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        sys.exit(f"soma ios: {exc}")
