#!/usr/bin/env python3
"""Compile Avix plain-text dictionary assets into compact little-endian binary files.

Outputs match Kotlin codecs byte-for-byte:
- fa_lexicon.bin / en_lexicon.bin -> CompactTrieLexicon (`AVIXLEX1`, version 1)
- ngram_base.bin                  -> CompactNgramModel  (`AVIXNGM1`, version 1)
"""

from __future__ import annotations

from collections import deque
from pathlib import Path
import re
import struct
from typing import Dict, List, Sequence, Tuple

LEXICON_MAGIC = b"AVIXLEX1"
NGRAM_MAGIC = b"AVIXNGM1"
FORMAT_VERSION = 1
MAX_UINT8 = 0xFF
MAX_UINT16 = 0xFFFF

_ARABIC_TO_PERSIAN = str.maketrans({
    "ي": "ی",
    "ك": "ک",
    "ة": "ه",
})
_WHITESPACE_RE = re.compile(r"\s+")


def normalize_fa(text: str) -> str:
    return text.translate(_ARABIC_TO_PERSIAN)


def normalize_key(text: str) -> str:
    return _WHITESPACE_RE.sub(" ", normalize_fa(text).strip()).lower()


def _utf16_code_units(word: str) -> Tuple[int, ...]:
    raw = word.encode("utf-16-le")
    count = len(raw) // 2
    return struct.unpack(f"<{count}H", raw)


class _TrieNode:
    __slots__ = ("id", "rank", "children", "sorted_edges")

    def __init__(self) -> None:
        self.id = 0
        self.rank = -1
        self.children: Dict[int, _TrieNode] = {}
        self.sorted_edges: List[Tuple[int, _TrieNode]] = []


def compile_lexicon_bytes(words: Sequence[str], normalize_persian: bool) -> bytes:
    """Build an `AVIXLEX1` little-endian binary trie from ordered words."""
    root = _TrieNode()
    next_rank = 0

    for raw in words:
        word = normalize_fa(raw.strip()) if normalize_persian else raw.strip()
        if not word:
            continue
        node = root
        for unit in _utf16_code_units(word):
            child = node.children.get(unit)
            if child is None:
                child = _TrieNode()
                node.children[unit] = child
            node = child
        if node.rank < 0:
            node.rank = next_rank
            next_rank += 1

    # Assign flat node IDs in BFS order to match CompactTrieLexicon.fromWords().
    nodes: List[_TrieNode] = [root]
    queue: deque[_TrieNode] = deque([root])
    total_edges = 0
    while queue:
        current = queue.popleft()
        current.sorted_edges = sorted(current.children.items(), key=lambda kv: kv[0])
        total_edges += len(current.sorted_edges)
        for _, child in current.sorted_edges:
            child.id = len(nodes)
            nodes.append(child)
            queue.append(child)

    node_count = len(nodes)
    edge_starts: List[int] = []
    edge_counts: List[int] = []
    ranks: List[int] = []
    edge_chars: List[int] = []
    edge_children: List[int] = []

    edge_idx = 0
    for node in nodes:
        edge_starts.append(edge_idx)
        edge_counts.append(len(node.sorted_edges))
        ranks.append(node.rank)
        for unit, child in node.sorted_edges:
            edge_chars.append(unit)
            edge_children.append(child.id)
            edge_idx += 1

    out = bytearray()
    out.extend(LEXICON_MAGIC)
    out.extend(struct.pack("<IIII", FORMAT_VERSION, node_count, next_rank, total_edges))
    if node_count:
        out.extend(struct.pack(f"<{node_count}i", *edge_starts))
        out.extend(struct.pack(f"<{node_count}i", *edge_counts))
        out.extend(struct.pack(f"<{node_count}i", *ranks))
    if total_edges:
        out.extend(struct.pack(f"<{total_edges}H", *edge_chars))
        out.extend(struct.pack(f"<{total_edges}i", *edge_children))
    return bytes(out)


def parse_next_words(lines: Sequence[str]) -> Dict[str, List[str]]:
    """Parse `key|cand1,cand2,...` lines, merging duplicate normalized keys."""
    merged: Dict[str, List[str]] = {}
    seen_per_key: Dict[str, set[str]] = {}

    for raw in lines:
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        sep = line.find("|")
        if sep <= 0 or sep >= len(line) - 1:
            continue
        key = normalize_key(line[:sep])
        if not key:
            continue

        dest = merged.setdefault(key, [])
        seen = seen_per_key.setdefault(key, set())
        for part in line[sep + 1 :].split(","):
            value = normalize_fa(part.strip())
            if value and value not in seen and len(dest) < MAX_UINT8:
                seen.add(value)
                dest.append(value)

        if not dest:
            merged.pop(key, None)
            seen_per_key.pop(key, None)

    return merged


def compile_ngram_bytes(seed_map: Dict[str, List[str]]) -> bytes:
    """Build an `AVIXNGM1` little-endian binary n-gram table."""
    sorted_entries = sorted(
        ((key.encode("utf-8"), values) for key, values in seed_map.items()),
        key=lambda item: item[0],
    )

    out = bytearray()
    out.extend(NGRAM_MAGIC)
    out.extend(struct.pack("<II", FORMAT_VERSION, len(sorted_entries)))

    for key_bytes, values in sorted_entries:
        if len(key_bytes) > MAX_UINT16:
            raise ValueError(f"Key exceeds UInt16 UTF-8 byte length: {len(key_bytes)}")
        if len(values) > MAX_UINT8:
            raise ValueError(f"Candidate count exceeds UInt8: {len(values)}")

        out.extend(struct.pack("<H", len(key_bytes)))
        out.extend(key_bytes)
        out.extend(struct.pack("<B", len(values)))

        for idx, value in enumerate(values):
            word_bytes = value.encode("utf-8")
            if len(word_bytes) > MAX_UINT16:
                raise ValueError(f"Candidate word exceeds UInt16 UTF-8 byte length: {len(word_bytes)}")
            score = max(1, min(MAX_UINT8, 255 - idx * 20))
            out.extend(struct.pack("<H", len(word_bytes)))
            out.extend(word_bytes)
            out.extend(struct.pack("<B", score))

    return bytes(out)


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    dict_dir = repo_root / "app" / "src" / "main" / "assets" / "dict"

    fa_words = (dict_dir / "fa_words.txt").read_text(encoding="utf-8").splitlines()
    en_words = (dict_dir / "en_words.txt").read_text(encoding="utf-8").splitlines()
    next_lines = (dict_dir / "next_words.txt").read_text(encoding="utf-8").splitlines()

    fa_bytes = compile_lexicon_bytes(fa_words, normalize_persian=True)
    en_bytes = compile_lexicon_bytes(en_words, normalize_persian=False)
    ngram_bytes = compile_ngram_bytes(parse_next_words(next_lines))

    (dict_dir / "fa_lexicon.bin").write_bytes(fa_bytes)
    (dict_dir / "en_lexicon.bin").write_bytes(en_bytes)
    (dict_dir / "ngram_base.bin").write_bytes(ngram_bytes)

    print(
        f"Built binaries in {dict_dir}:\n"
        f"  fa_lexicon.bin : {len(fa_bytes):,} bytes\n"
        f"  en_lexicon.bin : {len(en_bytes):,} bytes\n"
        f"  ngram_base.bin : {len(ngram_bytes):,} bytes"
    )


if __name__ == "__main__":
    main()
