#!/usr/bin/env python3
"""Validate project structure offline; this does not compile an iPadOS app."""

from __future__ import annotations

import argparse
from pathlib import Path
import plistlib
import re
import sys
import xml.etree.ElementTree as ET

from generate_project import APP_NAME, DEPLOYMENT_TARGET, previous_setting, render_project


TOKEN = re.compile(r'\s+|//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|[{}()=;,]|[^\s{}()=;,\"]+')
IDENTIFIER = re.compile(r"[0-9A-Fa-f]{24}")


class OpenStepParser:
    """Small strict parser for the subset of OpenStep used by project.pbxproj."""

    def __init__(self, text: str):
        self.tokens: list[str] = []
        position = 0
        for match in TOKEN.finditer(text):
            if match.start() != position:
                raise ValueError(f"Invalid project text at character {position}")
            position = match.end()
            token = match.group()
            if not token.isspace() and not token.startswith(("//", "/*")):
                self.tokens.append(token)
        if position != len(text):
            raise ValueError(f"Invalid project text at character {position}")
        self.position = 0

    def pop(self, expected: str | None = None) -> str:
        if self.position >= len(self.tokens):
            raise ValueError("Unexpected end of project")
        token = self.tokens[self.position]
        self.position += 1
        if expected is not None and token != expected:
            raise ValueError(f"Expected {expected!r}, got {token!r}")
        return token

    def peek(self) -> str | None:
        return self.tokens[self.position] if self.position < len(self.tokens) else None

    def value(self):
        if self.peek() == "{":
            self.pop("{")
            result = {}
            while self.peek() != "}":
                key = self.atom()
                if key in result:
                    raise ValueError(f"Duplicate project key: {key}")
                self.pop("=")
                result[key] = self.value()
                self.pop(";")
            self.pop("}")
            return result
        if self.peek() == "(":
            self.pop("(")
            result = []
            while self.peek() != ")":
                result.append(self.value())
                if self.peek() != ")":
                    self.pop(",")
            self.pop(")")
            return result
        return self.atom()

    def atom(self) -> str:
        token = self.pop()
        if token in ("{", "}", "(", ")", "=", ";", ","):
            raise ValueError(f"Expected an atom, got {token!r}")
        if token.startswith('"'):
            return re.sub(r"\\(.)", lambda match: {"n": "\n", "r": "\r", "t": "\t"}.get(match[1], match[1]), token[1:-1])
        return token

    def parse(self) -> dict:
        result = self.value()
        if self.peek() is not None or not isinstance(result, dict):
            raise ValueError("Project has trailing tokens or a non-dictionary root")
        return result


def check(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def values(value):
    if isinstance(value, dict):
        for child in value.values():
            yield from values(child)
    elif isinstance(value, list):
        for child in value:
            yield from values(child)
    else:
        yield value


def validate(root: Path) -> int:
    project_dir = root / f"{APP_NAME}.xcodeproj"
    project_path = project_dir / "project.pbxproj"
    check(project_path.is_file(), "Missing Xcode project; run Tools/generate_project.py")
    parsed = OpenStepParser(project_path.read_text(encoding="utf-8")).parse()
    objects = parsed.get("objects")
    check(isinstance(objects, dict) and bool(objects), "Project has no objects")
    check(all(IDENTIFIER.fullmatch(key) for key in objects), "Invalid PBX object identifier")
    for identifier, obj in objects.items():
        check(isinstance(obj, dict) and isinstance(obj.get("isa"), str), f"Object {identifier} has no isa")
    for value in values(parsed):
        if isinstance(value, str) and IDENTIFIER.fullmatch(value):
            check(value in objects, f"Dangling PBX object reference: {value}")

    project = objects[parsed["rootObject"]]
    check(project["isa"] == "PBXProject", "Root object is not a PBXProject")
    target_ids = project.get("targets", [])
    check(len(target_ids) == 1, "Expected exactly one app target")
    target_id = target_ids[0]
    target = objects[target_id]
    check(target.get("name") == APP_NAME and target.get("isa") == "PBXNativeTarget", "App target is incorrect")
    check(target.get("productType") == "com.apple.product-type.application", "Target is not an application")

    resolved: dict[str, Path] = {}

    def visit_group(identifier: str, base: Path, ancestors: frozenset[str]) -> None:
        check(identifier not in ancestors, f"Group cycle at {identifier}")
        obj = objects[identifier]
        tree = obj.get("sourceTree", "<group>")
        if tree == "BUILT_PRODUCTS_DIR":
            return
        check(tree == "<group>", f"Unexpected source tree: {tree}")
        path = base / obj.get("path", "")
        if obj["isa"] == "PBXGroup":
            for child in obj.get("children", []):
                visit_group(child, path, ancestors | {identifier})
        elif obj["isa"] == "PBXFileReference":
            check(path.is_file(), f"Missing source file: {path}")
            resolved[identifier] = path.resolve()

    visit_group(project["mainGroup"], root, frozenset())
    source_files = {path.resolve() for path in (root / "App").rglob("*.swift")}
    referenced_swift = {path for path in resolved.values() if path.suffix == ".swift"}
    check(source_files and source_files == referenced_swift, "App Swift files do not exactly match project file references")
    source_phases = [objects[identifier] for identifier in target["buildPhases"]
                     if objects[identifier]["isa"] == "PBXSourcesBuildPhase"]
    check(len(source_phases) == 1, "Expected exactly one sources build phase")
    build_files = source_phases[0]["files"]
    compiled_sources = [resolved[objects[identifier]["fileRef"]] for identifier in build_files]
    check(len(compiled_sources) == len(source_files) and set(compiled_sources) == source_files,
          "Sources build phase has missing or duplicate Swift files")

    package_refs = project.get("packageReferences", [])
    check(len(package_refs) == 1, "Expected one local package reference")
    package_id = package_refs[0]
    package = objects[package_id]
    check(package["isa"] == "XCLocalSwiftPackageReference", "Package is not local")
    check(package.get("relativePath") == "Packages/CarLifeCore", "Local package path is incorrect")
    check((root / package["relativePath"] / "Package.swift").is_file(), "Local Package.swift is missing")
    products = target.get("packageProductDependencies", [])
    check(len(products) == 1, "Expected CarLifeCore package product")
    package_product = objects[products[0]]
    check(package_product.get("productName") == "CarLifeCore" and package_product.get("package") == package_id,
          "Package product does not refer to CarLifeCore")
    frameworks = [objects[identifier] for identifier in target["buildPhases"]
                  if objects[identifier]["isa"] == "PBXFrameworksBuildPhase"]
    check(len(frameworks) == 1 and any(objects[identifier].get("productRef") == products[0]
                                     for identifier in frameworks[0]["files"]), "CarLifeCore is not linked")

    configuration_list = objects[target["buildConfigurationList"]]
    configurations = [objects[identifier] for identifier in configuration_list["buildConfigurations"]]
    check({configuration["name"] for configuration in configurations} == {"Debug", "Release"}, "Missing build configuration")
    for configuration in configurations:
        settings = configuration["buildSettings"]
        for key, expected in {"IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
                              "SWIFT_VERSION": "5.0", "TARGETED_DEVICE_FAMILY": "2",
                              "INFOPLIST_FILE": "App/Info.plist", "GENERATE_INFOPLIST_FILE": "NO",
                              "CODE_SIGN_STYLE": "Automatic", "SUPPORTS_MACCATALYST": "NO"}.items():
            check(settings.get(key) == expected, f"Incorrect {key} in {configuration['name']}")
        check(settings.get("PRODUCT_BUNDLE_IDENTIFIER"), "Empty bundle identifier")
        check(not settings.get("CODE_SIGN_ENTITLEMENTS"), "Default build unexpectedly enables an entitlement file")

    with (root / "App" / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    check(bool(info.get("NSLocalNetworkUsageDescription")), "Missing local network permission description")
    check(info.get("UIDeviceFamily") == [2], "Info.plist must target iPad")
    orientations = {"UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"}
    for key in ("UISupportedInterfaceOrientations", "UISupportedInterfaceOrientations~ipad"):
        check(set(info.get(key, [])) == orientations, f"Incorrect orientations in {key}")
    check(not info.get("NSBonjourServices"), "Default build must not declare guessed Bonjour services")
    check(info.get("UIApplicationSceneManifest", {}).get("UIApplicationSupportsMultipleScenes") is False,
          "Expected a single foreground app scene")

    scheme_path = project_dir / "xcshareddata" / "xcschemes" / f"{APP_NAME}.xcscheme"
    scheme = ET.parse(scheme_path).getroot()
    references = scheme.findall(".//BuildableReference")
    check(references and all(item.attrib.get("BlueprintIdentifier") == target_id for item in references),
          "Scheme does not reference the app target")
    check(scheme.find("ArchiveAction") is not None, "Scheme has no archive action")
    workspace = ET.parse(project_dir / "project.xcworkspace" / "contents.xcworkspacedata").getroot()
    check(workspace.tag == "Workspace", "Invalid project workspace XML")

    # Re-render in memory to check deterministic output and stale source lists.
    bundle_id = previous_setting(project_path, "PRODUCT_BUNDLE_IDENTIFIER")
    team = previous_setting(project_path, "DEVELOPMENT_TEAM") or ""
    expected_project, expected_scheme, expected_workspace = render_project(root, bundle_id, team)
    for path, expected in ((project_path, expected_project), (scheme_path, expected_scheme),
                           (project_dir / "project.xcworkspace" / "contents.xcworkspacedata", expected_workspace)):
        check(path.read_text(encoding="utf-8") == expected, f"Generated file is stale: {path.relative_to(root)}")

    print(f"PASS: {len(source_files)} Swift sources, {len(objects)} PBX objects, local CarLifeCore package, shared scheme, and Info.plist")
    print("This is structural validation only. Apple-framework compilation, signing, and device compatibility require Xcode on macOS.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, default=Path(__file__).resolve().parent.parent)
    args = parser.parse_args()
    try:
        return validate(args.project_root.resolve())
    except (ValueError, KeyError, OSError, ET.ParseError, plistlib.InvalidFileException) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
