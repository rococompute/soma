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
    # Recompile the application's interfaces and native objects on every build.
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

    commands = ["#!/bin/sh", "set -eu", "cd _build/solo5"]
    for source in sorted(project.glob("*.ml*")):
        if (project / "_build/solo5" / source.name).is_file():
            commands.append(shlex.join(["cp", "-f", "../../" + source.name, source.name]))
    for index in TopologicalSorter(dependencies).static_order():
        action = rules[index]["action"]
        if action[:2] != ["chdir", "_build/solo5"] or action[2][0] != "run":
            raise ValueError(f"unexpected application build action in {project}: {action}")
        commands.append(shlex.join(action[2][1:]))
    commands.append("cp main.exe ../../dist/soma.hvt")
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
