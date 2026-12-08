#!/usr/bin/env python3
"""Generates AmethystMusicLegacy.xcodeproj (objectVersion 46, opens in Xcode 7.3+).

Run after adding or removing files:  python3 tools/gen_project.py
"""
import hashlib
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "AmethystMusic")
PROJ = os.path.join(ROOT, "AmethystMusicLegacy.xcodeproj")
FRAMEWORKS = ["AVFoundation", "MediaPlayer", "MediaToolbox", "CoreMedia", "AudioToolbox", "Security",
              "SystemConfiguration", "CoreImage", "CoreGraphics", "QuartzCore", "MobileCoreServices", "UIKit", "Foundation"]


def uid(*parts):
    return hashlib.md5("/".join(parts).encode()).hexdigest()[:24].upper()


def q(s):
    if s and all(c.isalnum() or c in "._/" for c in s):
        return s
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def walk(sub, exts):
    out = []
    base = os.path.join(APP, sub)
    for d, dirs, files in os.walk(base):
        dirs[:] = sorted(x for x in dirs if not x.endswith(".lproj"))
        for f in sorted(files):
            if os.path.splitext(f)[1] in exts:
                out.append(os.path.relpath(os.path.join(d, f), APP))
    return out


# libwebp (decoder only): the server's covers are WebP, which UIImage can't decode before iOS 14.
sources = walk("Sources", {".m"}) + walk("ThirdParty", {".c"})
headers = walk("Sources", {".h", ".pch"}) + walk("ThirdParty", {".h"})
resources = walk("Resources", {".png", ".storyboard"})
lprojs = sorted(os.path.relpath(os.path.join(APP, "Resources/Localization", d), APP)
                for d in os.listdir(os.path.join(APP, "Resources/Localization")) if d.endswith(".lproj"))

FILETYPES = {".m": "sourcecode.c.objc", ".c": "sourcecode.c.c", ".h": "sourcecode.c.h", ".pch": "sourcecode.c.h", ".png": "image.png",
             ".storyboard": "file.storyboard", ".plist": "text.plist.xml", ".lproj": "folder"}

objects = {}
def add(id_, body):
    objects[id_] = body

# File references (paths relative to the AmethystMusic group)
def file_ref(rel):
    ext = os.path.splitext(rel)[1]
    fid = uid("ref", rel)
    add(fid, f"{{isa = PBXFileReference; lastKnownFileType = {FILETYPES[ext]}; name = {q(os.path.basename(rel))}; path = {q(rel)}; sourceTree = \"<group>\"; }}")
    return fid

src_refs = [(r, file_ref(r)) for r in sources]
hdr_refs = [(r, file_ref(r)) for r in headers]
res_refs = [(r, file_ref(r)) for r in resources + lprojs]
plist_ref = file_ref("Info.plist")

fw_refs = []
for fw in FRAMEWORKS:
    fid = uid("fw", fw)
    add(fid, f"{{isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = {fw}.framework; path = System/Library/Frameworks/{fw}.framework; sourceTree = SDKROOT; }}")
    fw_refs.append((fw, fid))

product = uid("product")
add(product, "{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = AmethystMusicLegacy.app; sourceTree = BUILT_PRODUCTS_DIR; }")

# Build files
def build_file(kind, rel, ref, extra=""):
    bid = uid("build", kind, rel)
    add(bid, f"{{isa = PBXBuildFile; fileRef = {ref}; {extra}}}")
    return bid

src_builds = [build_file("src", r, f) for r, f in src_refs]
res_builds = [build_file("res", r, f) for r, f in res_refs]
fw_builds = []
for fw, f in fw_refs:
    weak = 'settings = {ATTRIBUTES = (Weak, ); }; ' if fw in ("MediaToolbox",) else ""
    fw_builds.append(build_file("fw", fw, f, weak))

# Groups
app_group = uid("group", "app")
fw_group = uid("group", "frameworks")
products_group = uid("group", "products")
main_group = uid("group", "main")
children = [f for _, f in src_refs + hdr_refs + res_refs] + [plist_ref]
add(app_group, "{isa = PBXGroup; children = (" + ", ".join(children) + ", ); path = AmethystMusic; sourceTree = \"<group>\"; }")
add(fw_group, "{isa = PBXGroup; children = (" + ", ".join(f for _, f in fw_refs) + ", ); name = Frameworks; sourceTree = \"<group>\"; }")
add(products_group, "{isa = PBXGroup; children = (" + product + ", ); name = Products; sourceTree = \"<group>\"; }")
add(main_group, "{isa = PBXGroup; children = (" + ", ".join([app_group, fw_group, products_group]) + ", ); sourceTree = \"<group>\"; }")

# Phases
src_phase, res_phase, fw_phase = uid("phase", "src"), uid("phase", "res"), uid("phase", "fw")
add(src_phase, "{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (" + ", ".join(src_builds) + ", ); runOnlyForDeploymentPostprocessing = 0; }")
add(res_phase, "{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (" + ", ".join(res_builds) + ", ); runOnlyForDeploymentPostprocessing = 0; }")
add(fw_phase, "{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (" + ", ".join(fw_builds) + ", ); runOnlyForDeploymentPostprocessing = 0; }")

# Build settings
def settings(d):
    return "{" + " ".join(f"{k} = {v};" for k, v in d.items()) + " }"

common_proj = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ENABLE_MODULES": "NO",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_LINK_OBJC_RUNTIME": "NO",
    "CLANG_WARN_BOOL_CONVERSION": "YES",
    "CLANG_WARN_EMPTY_BODY": "YES",
    "CLANG_WARN_ENUM_CONVERSION": "YES",
    "CLANG_WARN_INT_CONVERSION": "YES",
    "CLANG_WARN_UNREACHABLE_CODE": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu99",
    "GCC_WARN_UNUSED_VARIABLE": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": "7.0",
    "SDKROOT": "iphoneos",
    "TARGETED_DEVICE_FAMILY": '"1,2"',
    "ENABLE_BITCODE": "NO",
}
proj_debug = dict(common_proj, **{"COPY_PHASE_STRIP": "NO", "GCC_OPTIMIZATION_LEVEL": "0", "ONLY_ACTIVE_ARCH": "YES",
                                  "GCC_PREPROCESSOR_DEFINITIONS": '("DEBUG=1", "$(inherited)")'})
proj_release = dict(common_proj, **{"COPY_PHASE_STRIP": "YES", "VALIDATE_PRODUCT": "YES"})
target_common = {
    "ARCHS": '"$(ARCHS_STANDARD)"',
    "GCC_PREFIX_HEADER": "AmethystMusic/Sources/AMPrefix.pch",
    "GCC_PRECOMPILE_PREFIX_HEADER": "YES",
    "HEADER_SEARCH_PATHS": '("$(SRCROOT)/AmethystMusic/Sources", "$(SRCROOT)/AmethystMusic/Sources/Core", "$(SRCROOT)/AmethystMusic/Sources/Player", "$(SRCROOT)/AmethystMusic/Sources/UI", "$(SRCROOT)/AmethystMusic/ThirdParty/libwebp")',
    # Scalar libwebp: HAVE_CONFIG_H makes it read ThirdParty/libwebp/src/webp/config.h instead of
    # assuming NEON sources on arm64.
    "GCC_PREPROCESSOR_DEFINITIONS": '("HAVE_CONFIG_H=1", "$(inherited)")',
    "INFOPLIST_FILE": "AmethystMusic/Info.plist",
    "PRODUCT_BUNDLE_IDENTIFIER": '"com.amethyst-music.ios"',
    "PRODUCT_NAME": "AmethystMusicLegacy",
    "CODE_SIGN_IDENTITY": '"iPhone Developer"',
    "ASSETCATALOG_COMPILER_APPICON_NAME": '""',
}

cfgs = {}
for scope, variants in (("proj", (("Debug", proj_debug), ("Release", proj_release))),
                        ("target", (("Debug", target_common), ("Release", target_common)))):
    ids = []
    for name, s in variants:
        cid = uid("cfg", scope, name)
        add(cid, f"{{isa = XCBuildConfiguration; buildSettings = {settings(s)}; name = {name}; }}")
        ids.append(cid)
    lid = uid("cfglist", scope)
    add(lid, "{isa = XCConfigurationList; buildConfigurations = (" + ", ".join(ids) + ", ); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }")
    cfgs[scope] = lid

target = uid("target")
add(target, "{isa = PBXNativeTarget; buildConfigurationList = " + cfgs["target"] + "; buildPhases = (" + ", ".join([src_phase, fw_phase, res_phase]) +
    ", ); buildRules = ( ); dependencies = ( ); name = AmethystMusicLegacy; productName = AmethystMusicLegacy; productReference = " + product +
    "; productType = \"com.apple.product-type.application\"; }")

project = uid("project")
add(project, "{isa = PBXProject; attributes = {LastUpgradeCheck = 0730; ORGANIZATIONNAME = \"Amethyst Music\"; }; buildConfigurationList = " + cfgs["proj"] +
    "; compatibilityVersion = \"Xcode 3.2\"; developmentRegion = English; hasScannedForEncodings = 0; knownRegions = (en, Base, ); mainGroup = " +
    main_group + "; productRefGroup = " + products_group + "; projectDirPath = \"\"; projectRoot = \"\"; targets = (" + target + ", ); }")

os.makedirs(PROJ, exist_ok=True)
with open(os.path.join(PROJ, "project.pbxproj"), "w") as f:
    f.write("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 46;\n\tobjects = {\n")
    for k in sorted(objects):
        f.write(f"\t\t{k} = {objects[k]};\n")
    f.write(f"\t}};\n\trootObject = {project};\n}}\n")

# Shared scheme so `xcodebuild -scheme AmethystMusicLegacy` works without opening Xcode first.
scheme_dir = os.path.join(PROJ, "xcshareddata", "xcschemes")
os.makedirs(scheme_dir, exist_ok=True)
ref = f'<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{target}" BuildableName = "AmethystMusicLegacy.app" BlueprintName = "AmethystMusicLegacy" ReferencedContainer = "container:AmethystMusicLegacy.xcodeproj"></BuildableReference>'
with open(os.path.join(scheme_dir, "AmethystMusicLegacy.xcscheme"), "w") as f:
    f.write(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "0730" version = "1.3">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            {ref}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref}
      </BuildableProductRunnable>
   </LaunchAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
''')
print(f"wrote {PROJ}: {len(sources)} sources, {len(resources)} resources, {len(lprojs)} localizations")
