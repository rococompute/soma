#!/usr/bin/env python3
"""Package checked Soma Mobile applications for iOS and watchOS."""
import argparse
import base64
import ctypes
import ipaddress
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
from urllib.parse import urlsplit


def publish(staged, output, identifier):
    if not output.exists():
        staged.rename(output)
        return
    if output.is_symlink() or not (output / "Info.plist").is_file():
        raise ValueError(f"{output} is not a Soma simulator bundle")
    with (output / "Info.plist").open("rb") as f:
        previous = plistlib.load(f)
    with (staged / "Info.plist").open("rb") as f:
        current = plistlib.load(f)
    if previous.get("CFBundleSupportedPlatforms") != current.get("CFBundleSupportedPlatforms"):
        raise ValueError(f"{output} belongs to a different platform")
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


def package_swift(source, destination, resources):
    # Standalone Swift embeds font bytes. Packaged targets load an equivalent
    # bundle resource so the compiler and the executable need no base64 copy.
    def font(match):
        name, encoded = match.groups()
        data = base64.b64decode(encoded, validate=True)
        ext = "otf" if data.startswith(b"OTTO") else "ttf"
        (resources / f"{name}.{ext}").write_bytes(data)
        return (f'private let {name} = Bundle.main.url(forResource: "{name}", withExtension: "{ext}")'
                '.flatMap { try? Data(contentsOf: $0) }')
    declaration = r'^private let (soma[0-9a-f]{32}) = Data\(base64Encoded: "([A-Za-z0-9+/=]+)"\)$'
    destination.write_text(re.sub(declaration, font, source.read_text(), flags=re.MULTILINE))


def local_host(host):
    """Whether ATS's NSAllowsLocalNetworking covers HOST: a private, loopback or
    link-local address, a .local name or an unqualified name."""
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        return host.endswith(".local") or "." not in host
    return address.is_private and not address in ipaddress.ip_network("100.64.0.0/10") or address.is_loopback or address.is_link_local


def voice_settings(args, voice):
    """The push-to-talk endpoint of a Mobile.GraphVoice or of a LiveApp that
    uses Mobile.VoiceInput or Mobile.VoiceTurn, or None."""
    given = [args.voice_url, args.voice_pin, args.voice_key_file]
    if not voice:
        if any(value is not None for value in given) or args.voice_fallback_url:
            raise ValueError("--voice-url, --voice-fallback-url, --voice-pin and --voice-key-file apply only to a Mobile.GraphVoice "
                             "or a LiveApp that uses Mobile.VoiceInput or Mobile.VoiceTurn")
        return None
    if any(value is None for value in given):
        raise ValueError("a Mobile.GraphVoice, Mobile.VoiceTurn or Mobile.VoiceInput needs --voice-url, --voice-pin and --voice-key-file "
                         "(agora prints the URL and pin with: node agora/watch/voice.cjs --info)")
    url = urlsplit(args.voice_url)
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
        raise ValueError("--voice-url must be an https:// URL without credentials, query or fragment")
    if not re.fullmatch(r"sha256/[A-Za-z0-9+/]{43}=", args.voice_pin):
        raise ValueError("--voice-pin must be the certificate's SPKI pin, sha256/ and 44 base64 characters")
    key = args.voice_key_file.read_text().strip()
    if not re.fullmatch(r"[\x21-\x7e]{16,512}", key):
        raise ValueError(f"{args.voice_key_file}: expected one bearer key of 16 to 512 printable characters")
    fallbacks = args.voice_fallback_url or []
    for fallback in fallbacks:
        url = urlsplit(fallback)
        if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
            raise ValueError("--voice-fallback-url must be an https:// URL without credentials, query or fragment")
    result = dict(SomaVoiceURL=args.voice_url, SomaVoicePin=args.voice_pin, SomaVoiceKey=key)
    if fallbacks:
        result["SomaVoiceFallbackURLs"] = fallbacks
    return result


def watch_project(project, swift, identifier, privacy, simulator, feed_url=None, icon=None, voice=None, feed_fallbacks=(), face_glyph=None):
    project.mkdir()
    app = project / "App"
    app.mkdir()
    package_swift(swift, app / "App.swift", app)
    face = swift.with_suffix(".complication.swift")
    targets = {}

    def target(name, product_type, bundle_id, sources, properties):
        settings = dict(PRODUCT_BUNDLE_IDENTIFIER=bundle_id, CODE_SIGN_STYLE="Automatic",
                        MARKETING_VERSION="1.0", CURRENT_PROJECT_VERSION="1")
        entry = dict(type=product_type, platform="watchOS", deploymentTarget="10.0",
                     sources=sources, settings=dict(base=settings),
                     info=dict(path=f"{name}-Info.plist", properties=properties))
        targets[name] = entry
        return entry

    props = dict(privacy, WKApplication=True, WKWatchOnly=True, CFBundleDisplayName=swift.stem)
    if simulator:
        props["SomaMobileTarget"] = "simulator"
    host = target("SomaWatch", "application", identifier, ["App"], props)
    if icon and icon.is_file():
        catalog = app / "Assets.xcassets" / "AppIcon.appiconset"
        catalog.mkdir(parents=True)
        shutil.copyfile(icon, catalog / "Icon.png")
        info = dict(version=1, author="soma")
        (catalog.parent / "Contents.json").write_text(json.dumps(dict(info=info)))
        (catalog / "Contents.json").write_text(json.dumps(dict(info=info, images=[
            dict(filename="Icon.png", platform="watchos", idiom="universal", size="1024x1024")])))
        host["settings"]["base"]["ASSETCATALOG_COMPILER_APPICON_NAME"] = "AppIcon"
    if face.is_file():
        shared = project / "Face"
        shared.mkdir()
        shutil.copyfile(face, shared / "Model.swift")
        runtime = "soma-watch-graph.swift" if feed_url else "soma-watch-face.swift"
        if face.read_text().startswith("// soma-live-snapshot\n"):
            runtime = "soma-watch-live.swift"
            if "// soma-navigation" in swift.read_text().splitlines():
                scheme = "soma-" + identifier.lower()
                props["CFBundleURLTypes"] = [dict(CFBundleURLName=identifier, CFBundleTypeRole="Viewer", CFBundleURLSchemes=[scheme])]
                props["SomaNavigationScheme"] = scheme
        shutil.copyfile(Path(__file__).with_name(runtime), shared / "Widget.swift")
        shutil.copyfile(Path(__file__).with_name("soma-watch-layout.swift"), shared / "Layout.swift")
        group = "group." + identifier
        extension = target("SomaWidget", "app-extension", identifier + ".widget", ["Face"],
                           dict(CFBundleDisplayName=swift.stem,
                                NSExtension={"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}))
        if "SomaNavigationScheme" in props:
            extension["info"]["properties"]["SomaNavigationScheme"] = props["SomaNavigationScheme"]
        icon_face = feed_url and face_glyph and face_glyph.is_file()
        if icon_face:
            assets = project / "FaceAssets.xcassets"
            assets.mkdir()
            info = dict(version=1, author="soma")
            (assets / "Contents.json").write_text(json.dumps(dict(info=info)))
            logo = icon if icon and icon.is_file() else face_glyph
            # WidgetKit checks the source pixels before SwiftUI scales the view.
            for name, source, pixels in [("FaceGlyph", face_glyph, 80), ("FaceInline", face_glyph, 20),
                                         ("FaceLogo", logo, 80)]:
                imageset = assets / (name + ".imageset")
                imageset.mkdir()
                subprocess.run(["sips", "-Z", str(pixels), str(source), "--out", str(imageset / "Image.png")],
                               check=True, stdout=subprocess.DEVNULL)
                (imageset / "Contents.json").write_text(json.dumps(dict(info=info, images=[
                    dict(filename="Image.png", idiom="universal", scale="2x")])))
            extension["sources"].append(assets.name)
        if feed_url:
            for properties in ([props] if icon_face else [props, extension["info"]["properties"]]):
                properties.update(privacy, SomaGraphURL=feed_url)
                if feed_fallbacks:
                    properties["SomaGraphFallbackURLs"] = list(feed_fallbacks)
                properties.setdefault("NSLocalNetworkUsageDescription", "Read the configured graph feed.")
                if any(urlsplit(u).scheme == "http" for u in (feed_url, *feed_fallbacks)):
                    properties.setdefault("NSAppTransportSecurity", {})["NSAllowsLocalNetworking"] = True
        host["sources"].append("Face")
        host["dependencies"] = [dict(target="SomaWidget", embed=True)]
        for name, flag in [("SomaWatch", "SOMA_WATCH_FACE"), ("SomaWidget", "SOMA_WIDGET_EXTENSION")]:
            if not feed_url:
                targets[name]["info"]["properties"]["SomaAppGroup"] = group
                targets[name]["entitlements"] = dict(path=f"{name}.entitlements", properties={
                    "com.apple.security.application-groups": [group]})
            targets[name]["settings"]["base"]["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "$(inherited) " + flag + (" SOMA_GRAPH_ICON_FACE" if icon_face else "")
        extension["settings"]["base"]["SKIP_INSTALL"] = "YES"
    icons = ["tag", "tag-fill"] if feed_url else []
    if voice:
        icons.extend(["microphone-stage", "stop-fill", "speaker-high", "warning"])
    if icons:
        host["settings"]["base"].setdefault("ASSETCATALOG_COMPILER_APPICON_NAME", "")
        assets = app / "Assets.xcassets"
        assets.mkdir(exist_ok=True)
        info = dict(version=1, author="soma")
        (assets / "Contents.json").write_text(json.dumps(dict(info=info)))
        for name in icons:
            imageset = assets / (name + ".imageset")
            imageset.mkdir()
            filename = name + ".svg"
            shutil.copyfile(Path(__file__).with_name(filename), imageset / filename)
            (imageset / "Contents.json").write_text(json.dumps(dict(info=info,
                images=[dict(filename=filename, idiom="universal")],
                properties={"preserves-vector-representation": True, "template-rendering-intent": "template"})))
    if voice:
        # Only the app records and talks; the complication never sees the key.
        shutil.copyfile(Path(__file__).with_name("soma-watch-voice.swift"), app / "Voice.swift")
        props.update(voice)
        props.setdefault("NSMicrophoneUsageDescription", "Record what you say after you tap the graph." if feed_url
                         else "Record what you say after you tap the microphone.")
        # The endpoint is a home-network address; the app pins its certificate itself.
        props.setdefault("NSAppTransportSecurity", {})["NSAllowsLocalNetworking"] = True
        conditions = host["settings"]["base"].get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "$(inherited)")
        host["settings"]["base"]["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = conditions + " SOMA_WATCH_VOICE"
    # A fallback through a VPN (Tailscale's 100.64/10) isn't local to ATS, which
    # then refuses an HTTP feed there and the voice endpoint's self-signed
    # certificate. The voice endpoint stays pinned by the app itself, so lift
    # ATS for such builds. NSAllowsArbitraryLoads is ignored next to
    # NSAllowsLocalNetworking, so it replaces it.
    plain = [u for u in (feed_url, *feed_fallbacks) if u and urlsplit(u).scheme == "http"]
    pinned = [voice["SomaVoiceURL"], *voice.get("SomaVoiceFallbackURLs", [])] if voice else []
    if any(not local_host(urlsplit(u).hostname) for u in plain + pinned):
        for properties in (t["info"]["properties"] for t in targets.values() if "info" in t):
            ats = properties.get("NSAppTransportSecurity")
            if ats is not None:
                ats.pop("NSAllowsLocalNetworking", None)
                ats["NSAllowsArbitraryLoads"] = True
    spec = dict(name="SomaWatch", targets=targets,
                schemes={"SomaWatch": {"build": {"targets": {"SomaWatch": "all"}}}})
    (project / "project.json").write_text(json.dumps(spec, indent=2))
    subprocess.run(["xcodegen", "generate", "--spec", "project.json"], cwd=project, check=True)


def main():
    platform_name = sys.argv[2]
    watch = platform_name == "watch"
    parser = argparse.ArgumentParser(prog="soma " + platform_name, description="Package a checked Soma Mobile application.")
    parser.add_argument("source", type=Path)
    parser.add_argument("--bundle-id", help="reverse-DNS application identifier")
    if watch:
        parser.add_argument("--feed-url", help="HTTP(S) endpoint for a Mobile.GraphApp")
        parser.add_argument("--feed-fallback-url", action="append",
                            help="another address of the same feed, tried when the first can't be reached (repeatable)")
        parser.add_argument("--voice-url", help="HTTPS push-to-talk endpoint for a Mobile.GraphVoice or Mobile.VoiceInput or Mobile.VoiceTurn")
        parser.add_argument("--voice-fallback-url", action="append",
                            help="another address of the same voice endpoint (same certificate and key), tried when the first can't be reached (repeatable)")
        parser.add_argument("--voice-pin", help="sha256/ SPKI pin of the voice endpoint's certificate")
        parser.add_argument("--voice-key-file", type=Path, help="file holding the voice endpoint's bearer key")
    destinations = parser.add_mutually_exclusive_group()
    destinations.add_argument("--device-project", type=Path, help="create a new signable Xcode project directory (requires XcodeGen)")
    destinations.add_argument("--output", type=Path, help="destination .app (default: beside source)")
    args = parser.parse_args(sys.argv[3:])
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
        parser.error("this target requires macOS with Xcode and the target Simulator SDK")
    if args.device_project:
        output = args.device_project.absolute()
        if output.exists():
            parser.error("choose a new directory for the device project")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=f".soma-{platform_name}-", dir=output.parent) as tmp:
        work = Path(tmp)
        subprocess.run([compiler, "build", str(source), "-o", str(work / source.with_suffix(".vo").name)], check=True)
        swift = work / source.with_suffix(".swift").name
        if not swift.is_file():
            raise ValueError("define main as a Mobile.app, Mobile.complication_app, Mobile.text_app, Mobile.live_app, or Mobile.portable_app in the application source")
        generated = swift.read_text()
        if watch and "// soma-requires: camera" in generated.splitlines():
            raise ValueError("watchOS does not support the Photo control")
        if not watch and "// soma-requires: watch-voice" in generated.splitlines():
            raise ValueError("Mobile.VoiceTurn or Mobile.VoiceInput requires soma watch")
        graph = "// soma-requires: watch-graph" in generated.splitlines()
        feed_url = getattr(args, "feed_url", None)
        if graph:
            if not watch:
                parser.error("Mobile.GraphApp requires soma watch")
            url = urlsplit(feed_url or "")
            if url.scheme not in ("https", "http") or not url.hostname or url.username or url.password or url.fragment:
                parser.error("supply an HTTP(S) --feed-url for this graph app")
        elif feed_url is not None:
            parser.error("--feed-url applies only to a Mobile.GraphApp")
        feed_fallbacks = getattr(args, "feed_fallback_url", None) or []
        if feed_fallbacks and not graph:
            parser.error("--feed-fallback-url applies only to a Mobile.GraphApp")
        for fallback in feed_fallbacks:
            url = urlsplit(fallback)
            if url.scheme not in ("https", "http") or not url.hostname or url.username or url.password or url.fragment:
                parser.error("--feed-fallback-url must be an HTTP(S) URL")
        privacy = privacy_settings(source, generated)
        if watch:
            voice = voice_settings(args, "// soma-requires: watch-voice" in generated.splitlines())
            project = work / "project"
            watch_project(project, swift, identifier, privacy, not args.device_project, feed_url,
                          source.with_suffix(".watch-icon.png"), voice, feed_fallbacks, source.with_suffix(".watch-face.png"))
            if args.device_project:
                project.rename(output)
                print(output / "SomaWatch.xcodeproj")
                return
            products = work / "DerivedData"
            subprocess.run(["xcodebuild", "-quiet", "-scheme", "SomaWatch", "-configuration", "Release",
                            "-destination", "generic/platform=watchOS Simulator",
                            "-derivedDataPath", str(products), "build"], cwd=project, check=True)
            publish(products / "Build/Products/Release-watchsimulator/SomaWatch.app", output, identifier)
            print(output)
            return
        if args.device_project:
            project = work / "device"
            app = project / "Sources"
            app.mkdir(parents=True)
            package_swift(swift, app / "App.swift", app)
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
        packaged = work / "PackagedApp.swift"
        package_swift(swift, packaged, bundle)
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
                        "-O", str(packaged), "-o", str(bundle / "SomaApp")], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", str(bundle)], check=True)
        publish(bundle, output, identifier)
    print(output)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        sys.exit(f"soma {sys.argv[2]}: {exc}")
