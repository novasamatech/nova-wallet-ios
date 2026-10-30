#!/usr/bin/env python3
"""Analytics capture kit helper: pbxproj registration, the facade hook and capture diffs.

Called by apply.sh, revert.sh and diff.sh; stdlib only, Python 3.8+.

  kit.py pbx-add <project.pbxproj> <target> <group-path> <subgroup> <file.swift>...
  kit.py pbx-remove <project.pbxproj>
  kit.py pbx-check <project.pbxproj>          exit 0 when no kit ids are present
  kit.py hook-add <AnalyticsFacadeFactory.swift>
  kit.py hook-remove <AnalyticsFacadeFactory.swift>
  kit.py hook-check <AnalyticsFacadeFactory.swift>   exit 0 when the hook is absent
  kit.py diff [--reference] <before.txt> <after.txt>
      exit 0 IDENTICAL, 1 DIFFERENT (or LEAK lines after), 2 REFUSED (empty capture, or a run log
      that is missing or does not end with EXITCODE:0; --reference lets <before.txt> have no log)
"""

import difflib
import hashlib
import re
import sys
from pathlib import Path

ID_PREFIX = "CA97C0DE"
ID_PATTERN = re.compile(ID_PREFIX + r"[0-9A-F]{16}")

HOOK_ANCHORS = [
    (
        "enum AnalyticsFacadeFactory {\n",
        "    static var captureFacade: AnalyticsServiceFacadeProtocol?\n\n",
    ),
    (
        "    static func createDefault() -> AnalyticsServiceFacadeProtocol {\n",
        "        if let captureFacade {\n            return captureFacade\n        }\n\n",
    ),
]


def fail(message):
    sys.stderr.write("kit.py: " + message + "\n")
    sys.exit(1)


def kit_id(role, name):
    digest = hashlib.md5((role + ":" + name).encode()).hexdigest().upper()
    return ID_PREFIX + digest[:16]


def insert_after(text, anchor, addition):
    if text.count(anchor) != 1:
        fail("expected exactly one anchor: " + anchor.strip())
    index = text.index(anchor) + len(anchor)
    return text[:index] + addition + text[index:]


def find_target_sources_phase(text, target):
    match = re.search(
        r"^\t\t[0-9A-F]{24} /\* " + re.escape(target) + r" \*/ = \{\n\t\t\tisa = PBXNativeTarget;\n(.*?)^\t\t\};\n",
        text,
        re.M | re.S,
    )
    if not match:
        fail("native target not found: " + target)
    phases = re.search(r"buildPhases = \((.*?)\);", match.group(1), re.S)
    sources = re.findall(r"([0-9A-F]{24}) /\* Sources \*/", phases.group(1) if phases else "")
    if len(sources) != 1:
        fail("expected one Sources phase in target " + target)
    return sources[0]


def find_group_children_end(text, group_path):
    pattern = re.compile(
        r"^\t\t[0-9A-F]{24} /\* [^\n]* \*/ = \{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = \(\n"
        r"(?:\t\t\t\t[^\n]*\n)*?(\t\t\t\);\n)\t\t\tpath = " + re.escape(group_path) + r";\n",
        re.M,
    )
    matches = list(pattern.finditer(text))
    if len(matches) != 1:
        fail("expected one group with path " + group_path + ", found " + str(len(matches)))
    return matches[0].start(1)


def pbx_add(pbxproj, target, group_path, subgroup, files):
    path = Path(pbxproj)
    text = path.read_text()

    if ID_PATTERN.search(text):
        fail("kit files are already registered in " + pbxproj)

    names = [Path(f).name for f in files]
    if len(set(names)) != len(names):
        fail("duplicate file names")

    group_id = kit_id("group", subgroup)
    refs = [(name, kit_id("ref", name), kit_id("build", name)) for name in names]

    build_lines = "".join(
        "\t\t{b} /* {n} in Sources */ = {{isa = PBXBuildFile; fileRef = {r} /* {n} */; }};\n".format(n=n, r=r, b=b)
        for n, r, b in refs
    )
    ref_lines = "".join(
        "\t\t{r} /* {n} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; "
        "path = {n}; sourceTree = \"<group>\"; }};\n".format(n=n, r=r)
        for n, r, _ in refs
    )
    group_block = (
        "\t\t{g} /* {s} */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{children}\t\t\t);\n"
        "\t\t\tpath = {s};\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n"
    ).format(g=group_id, s=subgroup, children="".join("\t\t\t\t{r} /* {n} */,\n".format(n=n, r=r) for n, r, _ in refs))
    phase_lines = "".join("\t\t\t\t{b} /* {n} in Sources */,\n".format(n=n, b=b) for n, _, b in refs)

    sources_id = find_target_sources_phase(text, target)
    children_end = find_group_children_end(text, group_path)
    text = text[:children_end] + "\t\t\t\t{g} /* {s} */,\n".format(g=group_id, s=subgroup) + text[children_end:]

    text = insert_after(text, "/* Begin PBXBuildFile section */\n", build_lines)
    text = insert_after(text, "/* Begin PBXFileReference section */\n", ref_lines)
    text = insert_after(text, "/* Begin PBXGroup section */\n", group_block)

    phase = re.search(
        r"^\t\t" + sources_id + r" /\* Sources \*/ = \{\n\t\t\tisa = PBXSourcesBuildPhase;\n"
        r"\t\t\tbuildActionMask = \d+;\n\t\t\tfiles = \(\n",
        text,
        re.M,
    )
    if not phase:
        fail("Sources phase body not found: " + sources_id)
    text = text[: phase.end()] + phase_lines + text[phase.end():]

    path.write_text(text)
    print("registered {} files in {} ({} group, Sources phase {})".format(len(refs), target, subgroup, sources_id))


def pbx_remove(pbxproj):
    path = Path(pbxproj)
    text = path.read_text()

    text = re.sub(r"^\t\t" + ID_PATTERN.pattern + r" /\* [^\n]* \*/ = \{\n(?:[^\n]*\n)*?\t\t\};\n", "", text, flags=re.M)
    kept = [line for line in text.splitlines(True) if not ID_PATTERN.search(line)]
    removed = len(text.splitlines(True)) - len(kept)
    text = "".join(kept)

    if ID_PATTERN.search(text):
        fail("kit ids are still present after removal")

    path.write_text(text)
    print("removed kit entries from {} ({} single-line entries)".format(pbxproj, removed))


def pbx_check(pbxproj):
    sys.exit(1 if ID_PATTERN.search(Path(pbxproj).read_text()) else 0)


def hook_add(source):
    path = Path(source)
    text = path.read_text()
    if "captureFacade" in text:
        fail("the capture facade hook is already present in " + source)
    for anchor, addition in HOOK_ANCHORS:
        text = insert_after(text, anchor, addition)
    path.write_text(text)
    print("added the capture facade hook to " + source)


def hook_remove(source):
    path = Path(source)
    text = path.read_text()
    for anchor, addition in HOOK_ANCHORS:
        block = anchor + addition
        if text.count(block) != 1:
            fail("hook block not found as inserted in " + source + "; remove it by hand")
        text = text.replace(block, anchor)
    if "captureFacade" in text:
        fail("captureFacade is still referenced in " + source)
    path.write_text(text)
    print("removed the capture facade hook from " + source)


def hook_check(source):
    sys.exit(1 if "captureFacade" in Path(source).read_text() else 0)


def scenarios(lines):
    result = {}
    order = []
    current = None
    for line in lines:
        if line.startswith("## "):
            current = line[3:]
            order.append(current)
            result[current] = []
        elif current is not None:
            result[current].append(line)
    return order, result


def counts(lines):
    def count(prefix):
        return sum(1 for line in lines if line.startswith(prefix))

    return "scenarios={} events={} nav={} leaks={}".format(count("## "), count("EVENT "), count("NAV "), count("LEAK "))


def run_log_path(capture_path):
    path = Path(capture_path)
    return path.with_suffix(".log") if path.suffix == ".txt" else Path(str(path) + ".log")


def refuse(message):
    print("REFUSED: " + message)
    sys.exit(2)


def check_capture(label, path, lines, is_reference):
    if not any(line.startswith("## ") for line in lines):
        refuse("the {} capture {} has no scenarios; a failed build or run leaves it empty".format(label, path))

    log = run_log_path(path)

    if is_reference and not log.is_file():
        return

    if not log.is_file():
        refuse(
            "the {} capture {} has no run log {}; only a committed reference capture may skip it "
            "(--reference, before only)".format(label, path, log)
        )

    log_lines = [line for line in log.read_text(errors="replace").splitlines() if line.strip()]
    last = log_lines[-1] if log_lines else "nothing"
    if last != "EXITCODE:0":
        refuse("the {} run failed or did not finish: {} ends with \"{}\", not EXITCODE:0".format(label, log, last[:60]))


def capture_diff(before_path, after_path, before_is_reference):
    before = Path(before_path).read_text().splitlines()
    after = Path(after_path).read_text().splitlines()
    leaks = sum(1 for line in after if line.startswith("LEAK "))

    print("before: " + counts(before))
    print("after:  " + counts(after))

    check_capture("before", before_path, before, before_is_reference)
    check_capture("after", after_path, after, False)

    if before == after and Path(before_path).read_bytes() == Path(after_path).read_bytes():
        print("IDENTICAL" + (" (but the after capture has LEAK lines)" if leaks else ""))
        sys.exit(1 if leaks else 0)

    if before == after:
        print("DIFFERENT only in line endings or the final newline")
        sys.exit(1)

    before_order, before_map = scenarios(before)
    after_order, after_map = scenarios(after)

    for name in before_order:
        if name not in after_map:
            print("only before: " + name)
        elif before_map[name] != after_map[name]:
            print("changed:     " + name)
    for name in after_order:
        if name not in before_map:
            print("only after:  " + name)

    sys.stdout.writelines(
        line + "\n" for line in difflib.unified_diff(before, after, before_path, after_path, lineterm="")
    )
    print("DIFFERENT")
    sys.exit(1)


def main():
    if len(sys.argv) < 3:
        fail("usage: see the header of " + sys.argv[0])

    command, args = sys.argv[1], sys.argv[2:]
    commands = {
        "pbx-add": lambda: pbx_add(args[0], args[1], args[2], args[3], args[4:]),
        "pbx-remove": lambda: pbx_remove(args[0]),
        "pbx-check": lambda: pbx_check(args[0]),
        "hook-add": lambda: hook_add(args[0]),
        "hook-remove": lambda: hook_remove(args[0]),
        "hook-check": lambda: hook_check(args[0]),
        "diff": lambda: (
            capture_diff(args[1], args[2], True) if args[0] == "--reference" else capture_diff(args[0], args[1], False)
        ),
    }
    if command not in commands:
        fail("unknown command " + command)
    commands[command]()


if __name__ == "__main__":
    main()
