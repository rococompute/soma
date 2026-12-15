#!/usr/bin/env python3
"""Export the configured application's Dune compile/link commands for Kykeon."""
from graphlib import TopologicalSorter
import json
from pathlib import Path
import shlex
import subprocess
import sys


def write_recipe(project, destination):
    # Libraries, manifest and the Mirage entry point are prepared offline.
    # Keep Dune's application rules and their edges for offline incremental builds.
    objects = Path("_build/solo5/.main.eobjs")
    targets = [*sorted((project / objects / "byte").glob("*.cmi")),
               *sorted((project / objects / "native").glob("*.cmx"))]
    if not targets:
        raise ValueError(f"{project} has no compiled application")
    rules = json.loads(subprocess.check_output(
        ["dune", "rules", "--profile", "release", "--format=json",
         *(t.relative_to(project) for t in targets), "_build/solo5/main.exe"],
        cwd=project))
    write_commands(project, destination, rules)


def write_commands(project, destination, rules):
    producers = {path: index for index, rule in enumerate(rules)
                 for path in rule["targets"]["files"]}
    dependencies = {}
    for index, rule in enumerate(rules):
        inputs = [dep["File"][1] for dep in rule["deps"] if "File" in dep]
        dependencies[index] = {producers[path] for path in inputs if path in producers}

    # Timestamps in a transported rootfs need not preserve build order. Compare
    # the editable sources with the copies Dune used for the packaged objects.
    # The compiler and library dependencies are fixed by this prepared overlay.
    commands = ["#!/bin/sh", "set -eu", "cd _build/solo5",
                "force=0", "if [ -e .guest-build-incomplete ]; then force=1; fi",
                ": > .guest-build-incomplete"]
    sources = {}
    for source in sorted(project.glob("*.ml*")):
        staged = Path("_build/solo5") / source.name
        if (project / staged).is_file():
            flag = f"source_{len(sources)}"
            sources[str(staged)] = flag
            original, copy = shlex.quote("../../" + source.name), shlex.quote(source.name)
            commands.extend([f"{flag}=0", f"if ! cmp -s {original} {copy}; then",
                             f"  cp {original} .guest-source.tmp",
                             f"  mv -f .guest-source.tmp {copy}", f"  {flag}=1", "fi"])

    for index in TopologicalSorter(dependencies).static_order():
        rule = rules[index]
        action = rule["action"]
        if action[:2] != ["chdir", "_build/solo5"] or action[2][0] != "run":
            raise ValueError(f"unexpected application build action in {project}: {action}")
        flags = ["force", *(f"built_{i}" for i in sorted(dependencies[index]))]
        flags.extend(sources[dep["File"][1]] for dep in rule["deps"]
                     if "File" in dep and dep["File"][1] in sources)
        checks = [f'[ "${flag}" = 1 ]' for flag in flags]
        for target in rule["targets"]["files"]:
            output = Path(target).relative_to("_build/solo5")
            checks.append(f"[ ! -f {shlex.quote(str(output))} ]")
        commands.extend([f"built_{index}=0", "if " + " || ".join(checks) + "; then",
                         "  " + shlex.join(action[2][1:]), f"  built_{index}=1", "fi"])

    commands.extend(["if ! cmp -s main.exe ../../dist/soma.hvt; then",
                     "  cp main.exe ../../dist/.soma.hvt.tmp",
                     "  mv -f ../../dist/.soma.hvt.tmp ../../dist/soma.hvt", "fi",
                     "rm -f .guest-build-incomplete"])
    (destination / "guest-build.sh").write_text("\n".join(commands) + "\n")

    makefile = destination / "Makefile"
    original = makefile.read_text()
    build = "\tdune build --profile release --root . $(BUILD_DIR)dist\n"
    if original.count(build) != 1:
        raise ValueError(f"unrecognized Mirage build target in {makefile}")
    makefile.unlink()  # staging may share inodes with the preparation tree
    makefile.write_text(original.replace(build, "\tsh guest-build.sh\n"))


if __name__ == "__main__":
    write_recipe(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
