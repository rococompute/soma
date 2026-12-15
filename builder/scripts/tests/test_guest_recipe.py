"""Check action selection and retry without requiring a Solo5 toolchain."""
import runpy
import subprocess
import tempfile
import unittest
from pathlib import Path

write_commands = runpy.run_path(str(Path(__file__).resolve().parents[2] /
                                     "toolchain/guest-build.py"))["write_commands"]


class GuestRecipeTest(unittest.TestCase):
    def test_incremental_build(self):
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp)
            build = project / "_build/solo5"
            build.mkdir(parents=True)
            (project / "dist").mkdir()
            (project / "Makefile").write_text("\tdune build --profile release --root . $(BUILD_DIR)dist\n")
            rules = []
            for source, target in [("a.ml", "a.o"), ("b.ml", "b.o")]:
                (project / source).write_text(source)
                (build / source).write_text(source)
                (build / target).write_text(source)
            for target, inputs in [("a.o", ["a.ml"]), ("b.o", ["b.ml"]), ("main.exe", ["a.o", "b.o"])]:
                script = 'echo "$1" >> actions; out=$1; shift; cat "$@" > "$out"; ! grep -q broken "$out"'
                rules.append({"targets": {"files": ["_build/solo5/" + target]},
                              "deps": [{"File": ["In_build_dir", "_build/solo5/" + i]} for i in inputs],
                              "action": ["chdir", "_build/solo5", ["run", "sh", "-c", script, "sh", target, *inputs]]})
            write_commands(project, project, rules)

            def actions(success=True):
                log = build / "actions"
                log.write_text("")
                result = subprocess.run(["sh", "guest-build.sh"], cwd=project)
                self.assertEqual(result.returncode == 0, success)
                return log.read_text().splitlines()

            self.assertEqual(actions(), ["main.exe"])
            self.assertEqual(actions(), [])
            (project / "b.ml").write_text("changed")
            self.assertEqual(actions(), ["b.o", "main.exe"])
            self.assertEqual((project / "dist/soma.hvt").read_text(), "a.mlchanged")
            (build / "a.o").unlink()
            self.assertEqual(actions(), ["a.o", "main.exe"])
            (project / "a.ml").write_text("broken")
            self.assertEqual(actions(False), ["a.o"])
            (project / "a.ml").write_text("fixed")
            self.assertEqual(set(actions()), {"a.o", "b.o", "main.exe"})
            self.assertEqual((project / "dist/soma.hvt").read_text(), "fixedchanged")


if __name__ == "__main__":
    unittest.main()
