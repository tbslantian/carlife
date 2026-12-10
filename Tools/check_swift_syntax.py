#!/usr/bin/env python3
"""Optional syntax-only check. Requires tree-sitter and tree-sitter-swift.

This catches parser errors, not type errors, SDK availability or linking errors.
The required macOS build check is Tools/check_on_mac.sh.
"""
from pathlib import Path
from tree_sitter import Language, Parser
import tree_sitter_swift

root = Path(__file__).resolve().parent.parent
parser = Parser(Language(tree_sitter_swift.language()))
files = sorted((root / "App").rglob("*.swift")) + sorted((root / "Packages").rglob("*.swift")) + sorted((root / "Tests").rglob("*.swift"))
failures = []
for path in files:
    tree = parser.parse(path.read_bytes())
    nodes = [tree.root_node]
    while nodes:
        node = nodes.pop()
        if node.type == "ERROR" or node.is_missing:
            failures.append(f"{path.relative_to(root)}:{node.start_point.row + 1}: {node.type}")
        nodes.extend(node.children)
if failures:
    raise SystemExit("\n".join(failures))
print(f"PASS: {len(files)} Swift files parse; no SDK typechecking was performed")
