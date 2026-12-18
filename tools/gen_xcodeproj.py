#!/usr/bin/env python3
"""Generate MoodifyiOS.xcodeproj/project.pbxproj from the source tree.

Run from the repo root:  python tools/gen_xcodeproj.py
Deterministic 24-hex UUIDs derived from relative paths so regeneration is stable.
Add/remove .swift files under MoodifyiOS/ and re-run this script.
"""
import hashlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP_DIR = os.path.join(ROOT, "MoodifyiOS")
PROJECT = os.path.join(ROOT, "MoodifyiOS.xcodeproj")
TARGET_NAME = "MoodifyiOS"
BUNDLE_ID = "com.moodify.player"


def uid(kind: str, relpath: str) -> str:
    h = hashlib.md5(f"{kind}:{relpath}".encode()).hexdigest().upper()
    return h[:24]


def collect():
    files = []
    for dirpath, dirnames, filenames in os.walk(APP_DIR):
        dirnames[:] = [d for d in dirnames if d not in {"__pycache__"}]
        for fn in sorted(filenames):
            if fn.endswith(".swift") or fn == "Assets.xcassets":
                full = os.path.join(dirpath, fn)
                rel = os.path.relpath(full, ROOT).replace(os.sep, "/")
                files.append(rel)
    # Assets.xcassets is a directory; walk() lists it as a dirname entry, handle explicitly.
    assets = os.path.join(APP_DIR, "Assets.xcassets")
    if os.path.isdir(assets):
        rel = "MoodifyiOS/Assets.xcassets"
        if rel not in files:
            files.append(rel)
    files = sorted(set(files) - {"MoodifyiOS/Assets.xcassets/Contents.json"})
    return files


def build_tree(files):
    """Return nested dict tree for group generation."""
    tree: dict = {}
    for rel in files:
        parts = rel.split("/")[1:]  # strip MoodifyiOS/
        node = tree
        for p in parts[:-1]:
            node = node.setdefault(p, {"_files": [], "_dirs": {}})["_dirs"]
        node.setdefault("_root", {"_files": [], "_dirs": {}})
        #.file placement handled below via path parents
    # simpler: build from paths
    root: dict = {"_files": [], "_dirs": {}}

    def ensure(parts):
        node = root
        for p in parts:
            node = node["_dirs"].setdefault(p, {"_files": [], "_dirs": {}})
        return node

    for rel in files:
        parts = rel.split("/")[1:]
        if len(parts) == 1:
            root["_files"].append(parts[0])
        else:
            ensure(parts[:-1])["_files"].append(parts[-1])
    return root


def group_lines(node, path_prefix, depth, out, file_refs, group_refs):
    indent = "\t" * depth
    for dname in sorted(node["_dirs"]):
        dpath = f"{path_prefix}/{dname}" if path_prefix else dname
        gid = uid("group", f"MoodifyiOS/{dpath}")
        group_refs.append((gid, dpath))
        children = []
        sub = node["_dirs"][dname]
        for f in sorted(sub["_files"]):
            frel = f"MoodifyiOS/{dpath}/{f}"
            fid = uid("file", frel)
            children.append((fid, f))
        for cd in sorted(sub["_dirs"]):
            children.append((uid("group", f"MoodifyiOS/{dpath}/{cd}"), cd))
        out.append(f"{indent}{gid} /* {dname} */ = {{")
        out.append(f"{indent}\tisa = PBXGroup;")
        out.append(f"{indent}\tchildren = (")
        for cid, cname in children:
            out.append(f"{indent}\t\t{cid} /* {cname} */,")
        out.append(f"{indent}\t);")
        out.append(f"{indent}\tpath = {dname};")
        out.append(f"{indent}\tsourceTree = \"<group>\";")
        out.append(f"{indent}}};")
        group_lines(sub, dpath, depth, out, file_refs, group_refs)


def main():
    files = collect()
    if not files:
        print("No source files found under MoodifyiOS/", file=sys.stderr)
        return 1
    tree = build_tree(files)

    build_files, file_refs = [], []
    for rel in files:
        if rel.endswith(".swift"):
            fid, bid = uid("file", rel), uid("build", rel)
            name = os.path.basename(rel)
            file_refs.append(f'\t\t{fid} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = "<group>"; }};')
            build_files.append((bid, fid, name))
        elif rel.endswith("Assets.xcassets"):
            fid, bid = uid("file", rel), uid("build", rel)
            file_refs.append(f'\t\t{fid} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>"; }};')
            build_files.append((bid, fid, "Assets.xcassets"))

    group_body: list[str] = []
    tmp_gid, tmp_grefs = [], []
    group_lines(tree, "", 2, group_body, file_refs, tmp_grefs)

    # Root group children: top-level files + top-level groups + asset catalog.
    root_children = []
    for f in sorted(tree["_files"]):
        root_children.append((uid("file", f"MoodifyiOS/{f}"), f))
    for d in sorted(tree["_dirs"]):
        root_children.append((uid("group", f"MoodifyiOS/{d}"), d))
    # Assets.xcassets is already included via tree["_files"] — do not append again
    # (a duplicated child reference makes Xcode reject the project as damaged).
    _seen = set()
    root_children = [c for c in root_children if not (c[0] in _seen or _seen.add(c[0]))]

    def q(s):
        return f'"{s}"' if (" " in s or "/" in s) else s

    lines = []
    lines.append("// !$*UTF8*$!")
    lines.append("{")
    lines.append("\tarchiveVersion = 1;")
    lines.append("\tclasses = {")
    lines.append("\t};")
    lines.append("\tobjectVersion = 77;")
    lines.append("\tobjects = {")
    lines.append("")
    lines.append("/* Begin PBXBuildFile section */")
    for bid, fid, name in build_files:
        lines.append(f"\t\t{bid} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fid} /* {name} */; }};" if name.endswith(".swift") else f"\t\t{bid} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {fid} /* {name} */; }};")
    lines.append("/* End PBXBuildFile section */")
    lines.append("")
    has_secrets = os.path.exists(os.path.join(ROOT, "Config", "Secrets.xcconfig"))
    if has_secrets:
        sid = uid("file", "../Config/Secrets.xcconfig")
        file_refs.append(f'\t\t{sid} /* Secrets.xcconfig */ = {{isa = PBXFileReference; lastKnownFileType = text.xcconfig; path = "../Config/Secrets.xcconfig"; sourceTree = "<group>"; }};')
        root_children.append((sid, "Secrets.xcconfig"))

    lines.append("/* Begin PBXFileReference section */")
    lines.extend(file_refs)
    # Product reference must be a real PBXFileReference object referenced by ID.
    # An inline dictionary here crashes Xcode 16's project parser
    # (-[__NSDictionaryM setContainer:] unrecognized selector / "project is damaged").
    lines.append(f'\t\t{uid("file", "MoodifyiOS.app")} /* MoodifyiOS.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = MoodifyiOS.app; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append(f'\t\t{uid("infoplist","")} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; }};')
    lines.append("/* End PBXFileReference section */")
    lines.append("")
    lines.append("/* Begin PBXFrameworksBuildPhase section */")
    lines.append(f"\t\t{uid('phase','frameworks')} /* Frameworks */ = {{")
    lines.append("\t\t\tisa = PBXFrameworksBuildPhase;")
    lines.append("\t\t\tbuildActionMask = 2147483647;")
    lines.append("\t\t\tfiles = (")
    lines.append("\t\t\t);")
    lines.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    lines.append("\t\t};")
    lines.append("/* End PBXFrameworksBuildPhase section */")
    lines.append("")
    lines.append("/* Begin PBXGroup section */")
    lines.append(f"\t\t{uid('group','MoodifyiOS')} /* {TARGET_NAME} */ = {{")
    lines.append("\t\t\tisa = PBXGroup;")
    lines.append("\t\t\tchildren = (")
    for cid, cname in root_children:
        lines.append(f"\t\t\t\t{cid} /* {cname} */,")
    lines.append(f"\t\t\t\t{uid('infoplist','')} /* Info.plist */,")
    lines.append("\t\t\t);")
    lines.append("\t\t\tpath = MoodifyiOS;")
    lines.append('\t\t\tsourceTree = "<group>";')
    lines.append("\t\t};")
    lines.extend(group_body)
    lines.append(f"\t\t{uid('group','root')} = {{")
    lines.append("\t\t\tisa = PBXGroup;")
    lines.append("\t\t\tchildren = (")
    lines.append(f"\t\t\t\t{uid('group','MoodifyiOS')} /* {TARGET_NAME} */,")
    lines.append("\t\t\t);")
    lines.append("\t\t\tsourceTree = \"<group>\";")
    lines.append("\t\t};")
    lines.append("/* End PBXGroup section */")
    lines.append("")
    lines.append("/* Begin PBXNativeTarget section */")
    lines.append(f"\t\t{uid('target',TARGET_NAME)} /* {TARGET_NAME} */ = {{")
    lines.append("\t\t\tisa = PBXNativeTarget;")
    lines.append("\t\t\tbuildConfigurationList = C0DEC0DE0000000000000001 /* Build configuration list for PBXNativeTarget */;")
    lines.append("\t\t\tbuildPhases = (")
    lines.append(f"\t\t\t\t{uid('phase','sources')} /* Sources */,")
    lines.append(f"\t\t\t\t{uid('phase','frameworks')} /* Frameworks */,")
    lines.append(f"\t\t\t\t{uid('phase','resources')} /* Resources */,")
    lines.append("\t\t\t);")
    lines.append("\t\t\tbuildRules = (")
    lines.append("\t\t\t);")
    lines.append("\t\t\tdependencies = (")
    lines.append("\t\t\t);")
    lines.append("\t\t\tname = MoodifyiOS;")
    lines.append("\t\t\tproductName = MoodifyiOS;")
    lines.append(f'\t\t\tproductReference = {uid("file", "MoodifyiOS.app")} /* MoodifyiOS.app */;')
    lines.append("\t\t\tproductType = \"com.apple.product-type.application\";")
    lines.append("\t\t};")
    lines.append("/* End PBXNativeTarget section */")
    lines.append("")
    lines.append("/* Begin PBXProject section */")
    lines.append(f"\t\t{uid('project','moodify')} /* Project object */ = {{")
    lines.append("\t\t\tisa = PBXProject;")
    lines.append("\t\t\tattributes = {")
    lines.append("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
    lines.append("\t\t\t\tLastSwiftUpdateCheck = 1600;")
    lines.append("\t\t\t\tLastUpgradeCheck = 1600;")
    lines.append("\t\t\t\tTargetAttributes = {")
    lines.append(f"\t\t\t\t\t{uid('target',TARGET_NAME)} = {{")
    lines.append("\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;")
    lines.append("\t\t\t\t\t};")
    lines.append("\t\t\t\t};")
    lines.append("\t\t\t};")
    lines.append("\t\t\tbuildConfigurationList = C0DEC0DE0000000000000002 /* Build configuration list for PBXProject */;")
    lines.append("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
    lines.append("\t\t\tdevelopmentRegion = en;")
    lines.append("\t\t\thasScannedForEncodings = 0;")
    lines.append("\t\t\tknownRegions = (")
    lines.append("\t\t\t\ten,")
    lines.append("\t\t\t\tBase,")
    lines.append("\t\t\t);")
    lines.append("\t\t\tmainGroup = " + uid('group','root') + ";")
    lines.append("\t\t\ttargets = (")
    lines.append(f"\t\t\t\t{uid('target',TARGET_NAME)} /* {TARGET_NAME} */,")
    lines.append("\t\t\t);")
    lines.append("\t\t};")
    lines.append("/* End PBXProject section */")
    lines.append("")
    lines.append("/* Begin PBXResourcesBuildPhase section */")
    lines.append(f"\t\t{uid('phase','resources')} /* Resources */ = {{")
    lines.append("\t\t\tisa = PBXResourcesBuildPhase;")
    lines.append("\t\t\tbuildActionMask = 2147483647;")
    lines.append("\t\t\tfiles = (")
    for bid, fid, name in build_files:
        if not name.endswith(".swift"):
            lines.append(f"\t\t\t\t{bid} /* {name} in Resources */,")
    lines.append("\t\t\t);")
    lines.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    lines.append("\t\t};")
    lines.append("/* End PBXResourcesBuildPhase section */")
    lines.append("")
    lines.append("/* Begin PBXSourcesBuildPhase section */")
    lines.append(f"\t\t{uid('phase','sources')} /* Sources */ = {{")
    lines.append("\t\t\tisa = PBXSourcesBuildPhase;")
    lines.append("\t\t\tbuildActionMask = 2147483647;")
    lines.append("\t\t\tfiles = (")
    for bid, fid, name in build_files:
        if name.endswith(".swift"):
            lines.append(f"\t\t\t\t{bid} /* {name} in Sources */,")
    lines.append("\t\t\t);")
    lines.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    lines.append("\t\t};")
    lines.append("/* End PBXSourcesBuildPhase section */")
    lines.append("")
    lines.append("/* Begin XCBuildConfiguration section */")
    proj_configs = [
        ("C0DEC0DE0000000000000003", "Debug", "YES", "DEBUG=1"),
        ("C0DEC0DE0000000000000004", "Release", "NO", ""),
    ]
    for cid, cname, dbg, defs in proj_configs:
        lines.append(f"\t\t{cid} /* {cname} */ = {{")
        lines.append("\t\t\tisa = XCBuildConfiguration;")
        lines.append("\t\t\tbuildSettings = {")
        lines.append("\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;")
        lines.append("\t\t\t\tSWIFT_VERSION = 5.0;")
        lines.append("\t\t\t\tTARGETED_DEVICE_FAMILY = \"1,2\";")
        if defs:
            lines.append(f"\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = (\"$(inherited)\", \"{defs}\");")
        lines.append("\t\t\t};")
        lines.append(f"\t\t\tname = {cname};")
        lines.append("\t\t};")
    # Target configs
    target_build_settings = [
        f"SDKROOT = iphoneos;",
        f"SUPPORTED_PLATFORMS = \"iphoneos iphonesimulator\";",
        f"ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;",
        f"CODE_SIGN_STYLE = Automatic;",
        f"DEVELOPMENT_TEAM = \"\";",
        f"INFOPLIST_FILE = MoodifyiOS/Info.plist;",
        f"INFOPLIST_KEY_UILaunchStoryboardName = \"\";",
        f"LD_RUNPATH_SEARCH_PATHS = (\"$(inherited)\", \"@executable_path/Frameworks\");",
        f"MARKETING_VERSION = 3.6.2;",
        f"CURRENT_PROJECT_VERSION = 30602;",
        f"PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};",
        f"PRODUCT_NAME = \"$(TARGET_NAME)\";",
        f"SWIFT_VERSION = 5.0;",
        f"GENERATE_INFOPLIST_FILE = NO;",
        f"IPHONEOS_DEPLOYMENT_TARGET = 17.0;",
    ]
    config_settings = {
        "Debug": ['SWIFT_OPTIMIZATION_LEVEL = "-Onone";', "ENABLE_PREVIEWS = YES;"],
        "Release": ['SWIFT_OPTIMIZATION_LEVEL = "-O";', "SWIFT_COMPILATION_MODE = wholemodule;",
                    "ENABLE_PREVIEWS = NO;"],
    }
    for cid, cname, _, _ in [
        ("C0DEC0DE0000000000000005", "Debug", "", ""),
        ("C0DEC0DE0000000000000006", "Release", "", ""),
    ]:
        lines.append(f"\t\t{cid} /* {cname} */ = {{")
        lines.append("\t\t\tisa = XCBuildConfiguration;")
        if has_secrets:
            lines.append(f"\t\t\tbaseConfigurationReference = {uid('file', '../Config/Secrets.xcconfig')} /* Secrets.xcconfig */;")
        lines.append("\t\t\tbuildSettings = {")
        for s in target_build_settings + config_settings[cname]:
            lines.append(f"\t\t\t\t{s}")
        lines.append("\t\t\t};")
        lines.append(f"\t\t\tname = {cname};")
        lines.append("\t\t};")
    lines.append("/* End XCBuildConfiguration section */")
    lines.append("")
    lines.append("/* Begin XCConfigurationList section */")
    lines.append("\t\tC0DEC0DE0000000000000001 /* Build configuration list for PBXNativeTarget \"MoodifyiOS\" */ = {")
    lines.append("\t\t\tisa = XCConfigurationList;")
    lines.append("\t\t\tbuildConfigurations = (")
    lines.append("\t\t\t\tC0DEC0DE0000000000000005 /* Debug */,")
    lines.append("\t\t\t\tC0DEC0DE0000000000000006 /* Release */,")
    lines.append("\t\t\t);")
    lines.append("\t\t\tdefaultConfigurationIsVisible = 0;")
    lines.append("\t\t\tdefaultConfigurationName = Release;")
    lines.append("\t\t};")
    lines.append("\t\tC0DEC0DE0000000000000002 /* Build configuration list for PBXProject \"MoodifyiOS\" */ = {")
    lines.append("\t\t\tisa = XCConfigurationList;")
    lines.append("\t\t\tbuildConfigurations = (")
    lines.append("\t\t\t\tC0DEC0DE0000000000000003 /* Debug */,")
    lines.append("\t\t\t\tC0DEC0DE0000000000000004 /* Release */,")
    lines.append("\t\t\t);")
    lines.append("\t\t\tdefaultConfigurationIsVisible = 0;")
    lines.append("\t\t\tdefaultConfigurationName = Release;")
    lines.append("\t\t};")
    lines.append("/* End XCConfigurationList section */")
    lines.append("\t};")
    lines.append("\trootObject = " + uid('project', 'moodify') + " /* Project object */;")
    lines.append("}")

    os.makedirs(PROJECT, exist_ok=True)
    out = "\n".join(lines) + "\n"
    with open(os.path.join(PROJECT, "project.pbxproj"), "w", encoding="utf-8", newline="\n") as f:
        f.write(out)

    # Shared scheme — xcodebuild -scheme requires it (not auto-created in CI).
    scheme_dir = os.path.join(PROJECT, "xcshareddata", "xcschemes")
    os.makedirs(scheme_dir, exist_ok=True)
    target_id = uid('target', TARGET_NAME)
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "MoodifyiOS.app"
               BlueprintName = "MoodifyiOS"
               ReferencedContainer = "container:MoodifyiOS.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES"
      shouldAutocreateTestPlan = "YES">
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
'''
    with open(os.path.join(scheme_dir, "MoodifyiOS.xcscheme"), "w", encoding="utf-8", newline="\n") as f:
        f.write(scheme)
    print(f"Wrote {len(files)} files -> MoodifyiOS.xcodeproj/project.pbxproj (+ shared scheme)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
