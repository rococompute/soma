"""Check generated feature requirements against adjacent iOS configuration."""
import json
from pathlib import Path
import runpy
import sys
import tempfile

root, generated = map(Path, sys.argv[1:])
privacy = runpy.run_path(str(root / "topbin/soma-ios.py"))["privacy_settings"]
with tempfile.TemporaryDirectory() as directory:
    source = Path(directory) / "demo.soma"
    swift = generated.read_text()
    assert privacy(source, "") == {}
    config = source.with_suffix(".ios.json")
    for data, missing in [({}, "camera"), ({"camera": "Photograph"}, "microphone")]:
        config.write_text(json.dumps(data))
        try:
            privacy(source, swift)
        except ValueError as exc:
            assert missing in str(exc)
        else:
            raise AssertionError("accepted missing usage description")
    config.write_text(json.dumps(dict(camera="Photo", microphone="Sound", localNetwork="Catalog")))
    assert privacy(source, swift) == {
        "NSCameraUsageDescription": "Photo",
        "NSMicrophoneUsageDescription": "Sound",
        "NSLocalNetworkUsageDescription": "Catalog",
        "NSAppTransportSecurity": {"NSAllowsLocalNetworking": True},
    }
