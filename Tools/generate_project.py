#!/usr/bin/env python3
"""Generate CarLifePad.xcodeproj with Python's standard library only.

Run this after adding or removing Swift files under App/. Xcode itself is only
required to compile, run, sign, or archive the resulting project.
"""

from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import re
import sys
from xml.sax.saxutils import escape


APP_NAME = "CarLifePad"
DEFAULT_BUNDLE_ID = "org.carlifepad.receiver"
DEPLOYMENT_TARGET = "16.0"


def object_id(kind: str, name: str = "") -> str:
    return hashlib.sha1(f"{APP_NAME}:{kind}:{name}".encode("utf-8")).hexdigest()[:24].upper()


def quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def previous_setting(project_path: Path, key: str) -> str | None:
    if not project_path.exists():
        return None
    text = project_path.read_text(encoding="utf-8")
    match = re.search(rf"\b{re.escape(key)}\s*=\s*\"([^\"]*)\"\s*;", text)
    if not match:
        match = re.search(rf"\b{re.escape(key)}\s*=\s*([^;\s]+)\s*;", text)
    return match.group(1) if match else None


def render_project(root: Path, bundle_id: str, team: str) -> tuple[str, str, str]:
    sources = sorted(path.relative_to(root / "App").as_posix()
                     for path in (root / "App").rglob("*.swift"))
    if not sources:
        raise ValueError("App/ contains no Swift source files yet.")
    for required in ("App/Info.plist", "Packages/CarLifeCore/Package.swift"):
        if not (root / required).is_file():
            raise ValueError(f"Required file is missing: {required}")

    project = object_id("project")
    target = object_id("target")
    root_group = object_id("group", "root")
    app_group = object_id("group", "App")
    products_group = object_id("group", "Products")
    product = object_id("product")
    info = object_id("file", "Info.plist")
    package = object_id("local-package", "CarLifeCore")
    package_product = object_id("package-product", "CarLifeCore")
    package_build = object_id("package-build", "CarLifeCore")
    sources_phase = object_id("phase", "sources")
    frameworks_phase = object_id("phase", "frameworks")
    resources_phase = object_id("phase", "resources")
    project_configs = object_id("configuration-list", "project")
    target_configs = object_id("configuration-list", "target")

    lines = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {};",
             "\tobjectVersion = 56;", "\tobjects = {"]

    def add(identifier: str, isa: str, fields: list[str]) -> None:
        lines.append(f"\t\t{identifier} = {{")
        lines.append(f"\t\t\tisa = {isa};")
        lines.extend(f"\t\t\t{field}" for field in fields)
        lines.append("\t\t};")

    def array(key: str, items: list[str]) -> str:
        return f"{key} = (" + ", ".join(items) + ("," if items else "") + ");"

    for source in sources:
        add(object_id("build-file", source), "PBXBuildFile", [f"fileRef = {object_id('file', source)};"])
        add(object_id("file", source), "PBXFileReference", [
            "lastKnownFileType = sourcecode.swift;", f"path = {quote(source)};", 'sourceTree = "<group>";'])
    add(info, "PBXFileReference", ["lastKnownFileType = text.plist.xml;", 'path = "Info.plist";', 'sourceTree = "<group>";'])
    add(product, "PBXFileReference", ["explicitFileType = wrapper.application;", "includeInIndex = 0;",
                                        f"path = {quote(APP_NAME + '.app')};", "sourceTree = BUILT_PRODUCTS_DIR;"])
    add(package_build, "PBXBuildFile", [f"productRef = {package_product};"])
    add(sources_phase, "PBXSourcesBuildPhase", ["buildActionMask = 2147483647;",
        array("files", [object_id("build-file", source) for source in sources]), "runOnlyForDeploymentPostprocessing = 0;"])
    add(frameworks_phase, "PBXFrameworksBuildPhase", ["buildActionMask = 2147483647;",
        array("files", [package_build]), "runOnlyForDeploymentPostprocessing = 0;"])
    add(resources_phase, "PBXResourcesBuildPhase", ["buildActionMask = 2147483647;", "files = ();",
        "runOnlyForDeploymentPostprocessing = 0;"])
    add(root_group, "PBXGroup", [array("children", [app_group, products_group]), 'sourceTree = "<group>";'])
    add(app_group, "PBXGroup", [array("children", [object_id("file", source) for source in sources] + [info]),
                                'path = "App";', 'sourceTree = "<group>";'])
    add(products_group, "PBXGroup", [array("children", [product]), 'name = "Products";', 'sourceTree = "<group>";'])
    add(target, "PBXNativeTarget", [f"buildConfigurationList = {target_configs};",
        array("buildPhases", [sources_phase, frameworks_phase, resources_phase]), "buildRules = ();", "dependencies = ();",
        f"name = {quote(APP_NAME)};", array("packageProductDependencies", [package_product]),
        f"productName = {quote(APP_NAME)};", f"productReference = {product};",
        'productType = "com.apple.product-type.application";'])
    add(project, "PBXProject", [
        "attributes = { BuildIndependentTargetsInParallel = YES; LastSwiftUpdateCheck = 1500; LastUpgradeCheck = 1500; "
        f"TargetAttributes = {{ {target} = {{ CreatedOnToolsVersion = 15.0; }}; }}; }};",
        f"buildConfigurationList = {project_configs};", 'compatibilityVersion = "Xcode 14.0";',
        'developmentRegion = "en";', "hasScannedForEncodings = 0;", 'knownRegions = ("en", "Base",);',
        f"mainGroup = {root_group};", array("packageReferences", [package]), f"productRefGroup = {products_group};",
        'projectDirPath = "";', 'projectRoot = "";', array("targets", [target])])
    add(package, "XCLocalSwiftPackageReference", ['relativePath = "Packages/CarLifeCore";'])
    add(package_product, "XCSwiftPackageProductDependency", [f"package = {package};", 'productName = "CarLifeCore";'])

    for configuration in ("Debug", "Release"):
        debug = configuration == "Debug"
        project_settings = {
            "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
            "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES", "COPY_PHASE_STRIP": "NO" if debug else "YES",
            "DEBUG_INFORMATION_FORMAT": quote("dwarf" if debug else "dwarf-with-dsym"),
            "ENABLE_STRICT_OBJC_MSGSEND": "YES", "GCC_C_LANGUAGE_STANDARD": quote("gnu17"),
            "GCC_NO_COMMON_BLOCKS": "YES", "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
            "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0",
        }
        if debug:
            project_settings["ENABLE_TESTABILITY"] = "YES"
            project_settings["GCC_OPTIMIZATION_LEVEL"] = "0"
            project_settings["ONLY_ACTIVE_ARCH"] = "YES"
        target_settings = {
            "CODE_SIGN_STYLE": "Automatic", "CURRENT_PROJECT_VERSION": "11", "DEVELOPMENT_TEAM": quote(team),
            "GENERATE_INFOPLIST_FILE": "NO", "INFOPLIST_FILE": quote("App/Info.plist"),
            "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET, "LD_RUNPATH_SEARCH_PATHS": '("$(inherited)", "@executable_path/Frameworks",)',
            "MARKETING_VERSION": "0.3.0", "PRODUCT_BUNDLE_IDENTIFIER": quote(bundle_id),
            "PRODUCT_NAME": quote("$(TARGET_NAME)"), "SUPPORTED_PLATFORMS": quote("iphoneos iphonesimulator"),
            "SUPPORTS_MACCATALYST": "NO", "SWIFT_EMIT_LOC_STRINGS": "YES",
            "SWIFT_OPTIMIZATION_LEVEL": quote("-Onone" if debug else "-O"), "SWIFT_VERSION": "5.0",
            "TARGETED_DEVICE_FAMILY": quote("2"),
        }
        if debug:
            target_settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = quote("DEBUG $(inherited)")
        else:
            target_settings["SWIFT_COMPILATION_MODE"] = "wholemodule"
        for kind, settings in (("project", project_settings), ("target", target_settings)):
            settings_text = "buildSettings = { " + " ".join(f"{key} = {value};" for key, value in sorted(settings.items())) + " };"
            add(object_id("configuration", f"{kind}-{configuration}"), "XCBuildConfiguration", [settings_text, f"name = {quote(configuration)};"])
    for kind, identifier in (("project", project_configs), ("target", target_configs)):
        add(identifier, "XCConfigurationList", [
            array("buildConfigurations", [object_id("configuration", f"{kind}-{configuration}") for configuration in ("Debug", "Release")]),
            "defaultConfigurationIsVisible = 0;", 'defaultConfigurationName = "Release";'])

    lines.extend(["\t};", f"\trootObject = {project};", "}", ""])
    reference = (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" '
                 f'BuildableName="{escape(APP_NAME)}.app" BlueprintName="{escape(APP_NAME)}" '
                 f'ReferencedContainer="container:{escape(APP_NAME)}.xcodeproj"/>')
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1500" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
        {reference}
      </BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
    <Testables/>
  </TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable>
  </ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
    workspace = '''<?xml version="1.0" encoding="UTF-8"?>
<Workspace version="1.0"><FileRef location="self:"/></Workspace>
'''
    return "\n".join(lines), scheme, workspace


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--bundle-id", help="Bundle ID; defaults to CARLIFEPAD_BUNDLE_ID, the existing project, then org.carlifepad.receiver")
    parser.add_argument("--team", help="Apple development team ID; defaults to CARLIFEPAD_TEAM, the existing project, then empty")
    parser.add_argument("--check", action="store_true", help="Check whether generated files are current without writing")
    args = parser.parse_args()
    root = args.project_root.resolve()
    project_dir = root / f"{APP_NAME}.xcodeproj"
    project_path = project_dir / "project.pbxproj"
    bundle_id = args.bundle_id or os.environ.get("CARLIFEPAD_BUNDLE_ID") or previous_setting(project_path, "PRODUCT_BUNDLE_IDENTIFIER") or DEFAULT_BUNDLE_ID
    team = args.team if args.team is not None else os.environ.get("CARLIFEPAD_TEAM", previous_setting(project_path, "DEVELOPMENT_TEAM") or "")
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", bundle_id):
        parser.error("Bundle ID must contain dot-separated letters, digits, or hyphens.")
    if team and not re.fullmatch(r"[A-Za-z0-9]{10}", team):
        parser.error("Development team ID must be empty or a 10-character Apple team ID.")
    try:
        project, scheme, workspace = render_project(root, bundle_id, team)
    except ValueError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    generated = {
        project_path: project,
        project_dir / "xcshareddata" / "xcschemes" / f"{APP_NAME}.xcscheme": scheme,
        project_dir / "project.xcworkspace" / "contents.xcworkspacedata": workspace,
    }
    stale = [path for path, content in generated.items()
             if not path.is_file() or path.read_text(encoding="utf-8") != content]
    if args.check:
        for path in stale:
            print(f"OUT OF DATE: {path.relative_to(root)}")
        if stale:
            return 1
        print("Generated Xcode project is current.")
        return 0
    for path, content in generated.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("w", encoding="utf-8", newline="\n") as stream:
            stream.write(content)
    print(f"Generated {project_dir.name}: {len(list((root / 'App').rglob('*.swift')))} Swift source files")
    print(f"Bundle ID: {bundle_id}; development team: {team or '(select in Xcode)'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
