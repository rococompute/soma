#!/usr/bin/env python3
"""Package a checked Mobile.app for the local iOS simulator."""
import argparse
import ctypes
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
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


def privacy_settings(source, swift):
    config = source.with_suffix(".ios.json")
    settings = json.loads(config.read_text()) if config.exists() else {}
    keys = {"localNetwork": "NSLocalNetworkUsageDescription",
            "camera": "NSCameraUsageDescription", "microphone": "NSMicrophoneUsageDescription"}
    if not isinstance(settings, dict) or settings.keys() - keys.keys():
        raise ValueError(f"{config}: expected localNetwork, camera or microphone usage descriptions")
    plist = {}
    for key, description in settings.items():
        if not isinstance(description, str) or not description.strip():
            raise ValueError(f"{config}: {key} requires a nonempty description")
        plist[keys[key]] = description
    for key in ("camera", "microphone"):
        if f"// soma-requires: {key}" in swift.splitlines() and key not in settings:
            raise ValueError(f"{config}: supply a {key} usage description for this control")
    if "localNetwork" in settings:
        plist["NSAppTransportSecurity"] = {"NSAllowsLocalNetworking": True}
    return plist


def main():
    parser = argparse.ArgumentParser(prog="soma ios", description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--bundle-id", help="reverse-DNS application identifier")
    destinations = parser.add_mutually_exclusive_group()
    destinations.add_argument("--device-project", type=Path, help="create a new signable Xcode project directory (requires XcodeGen)")
    destinations.add_argument("--output", type=Path, help="destination .app (default: beside source)")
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
    if args.device_project:
        output = args.device_project.absolute()
        if output.exists():
            parser.error("choose a new directory for the device project")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".soma-ios-", dir=output.parent) as tmp:
        work = Path(tmp)
        subprocess.run([compiler, "build", str(source), "-o", str(work / source.with_suffix(".vo").name)], check=True)
        swift = work / source.with_suffix(".swift").name
        if not swift.is_file():
            raise ValueError("define main as a Mobile.app, Mobile.text_app, Mobile.live_app, or Mobile.portable_app in the application source")
        privacy = privacy_settings(source, swift.read_text())
        if args.device_project:
            project = work / "device"
            app = project / "Sources"
            app.mkdir(parents=True)
            shutil.copyfile(swift, app / "App.swift")
            props = dict(privacy, UILaunchScreen={})
            target = dict(type="application", platform="iOS", deploymentTarget="17.0",
                          sources=["Sources"], info=dict(path="Info.plist", properties=props),
                          settings=dict(base=dict(PRODUCT_BUNDLE_IDENTIFIER=identifier,
                                                  CODE_SIGN_STYLE="Automatic",
                                                  MARKETING_VERSION="1.0", CURRENT_PROJECT_VERSION="1")))
            (project / "project.json").write_text(json.dumps(dict(name="SomaMobile", targets={"SomaMobile": target})))
            subprocess.run(["xcodegen", "generate", "--spec", "project.json"], cwd=project, check=True)
            project.rename(output)
            print(output / "SomaMobile.xcodeproj")
            return
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        bundle = work / output.name
        bundle.mkdir()
        with (bundle / "Info.plist").open("wb") as f:
            plistlib.dump(dict(CFBundleExecutable="SomaApp", CFBundleIdentifier=identifier,
                               CFBundleName=source.stem, CFBundlePackageType="APPL",
                               CFBundleVersion="1", CFBundleShortVersionString="1.0",
                               CFBundleSupportedPlatforms=["iPhoneSimulator"], UIDeviceFamily=[1, 2],
                               MinimumOSVersion="17.0", LSRequiresIPhoneOS=True,
                               UILaunchScreen={}, SomaMobileTarget="simulator",
                               **privacy), f)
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
