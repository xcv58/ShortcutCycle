#!/usr/bin/env python3
import json
from pathlib import Path
import subprocess
import sys


PACKAGE = Path(__file__).resolve().parents[1] / "ShortcutCycle"


def model_references(objects, group, prefix=Path()):
    for key in group["children"]:
        child = objects[key]
        path = prefix / child.get("path", "")
        if child["isa"] == "PBXGroup":
            yield from model_references(objects, child, path)
        elif child["isa"] == "PBXFileReference" and path.suffix == ".swift":
            yield str(path), key


def main():
    project = PACKAGE / "ShortcutCycle.xcodeproj/project.pbxproj"
    result = subprocess.run(["plutil", "-convert", "json", "-o", "-", str(project)],
                            check=True, capture_output=True, text=True)
    objects = json.loads(result.stdout)["objects"]
    model_root = PACKAGE / "ShortcutCycle/Models"
    models = {str(path.relative_to(model_root)) for path in model_root.rglob("*.swift")}
    model_group, = (obj for obj in objects.values()
                    if obj["isa"] == "PBXGroup" and obj.get("path") == "Models")
    references = dict(model_references(objects, model_group))
    errors = [f"Xcode references missing model {path}" for path in sorted(references.keys() - models)]
    for target_name in ("ShortcutCycle", "ShortcutCycleTests"):
        target, = (obj for obj in objects.values()
                   if obj["isa"] == "PBXNativeTarget" and obj.get("name") == target_name)
        sources = {
            objects[build_file]["fileRef"]
            for phase in map(objects.__getitem__, target["buildPhases"])
            if phase["isa"] == "PBXSourcesBuildPhase"
            for build_file in phase["files"]
            if "fileRef" in objects[build_file]
        }
        for path in sorted(models):
            if references.get(path) not in sources:
                errors.append(f"Add Models/{path} to the Xcode {target_name} sources")

    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    print(f"Verified {len(models)} Swift model files in both Xcode targets")
    return 0


if __name__ == "__main__":
    sys.exit(main())
