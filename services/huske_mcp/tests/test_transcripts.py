from __future__ import annotations

from datetime import datetime, timedelta
from pathlib import Path

from huske_mcp.transcripts import (
    iter_transcript_paths,
    parse_transcript,
    window_transcript,
)


def write_transcript(root: Path) -> Path:
    start = datetime.fromisoformat("2026-07-30T09:00:00-03:00")
    end = start + timedelta(minutes=10)
    path = root / "2026-07-30" / "090000_abcd1234_001.md"
    path.parent.mkdir(parents=True)
    path.write_text(
        f"""---
session_id: 20260730T090000_abcd1234
chunk_seq: 1
date: 2026-07-30
start_time: {start.isoformat()}
end_time: {end.isoformat()}
language: pt
---

# 09:00 - 09:10

[09:00:00 · system] Vamos revisar o orçamento do trimestre.

[09:01:00 · mic] Aprovado, com limite de vinte mil reais.
""",
        encoding="utf-8",
    )
    return path


def test_parse_and_window(tmp_path: Path) -> None:
    root = tmp_path / "transcripts"
    path = write_transcript(root)
    transcript = parse_transcript(path, root)
    assert transcript.session_id.endswith("abcd1234")
    assert [run.source for run in transcript.runs] == ["system", "mic"]
    passages = window_transcript(transcript)
    assert len(passages) == 1
    assert "orçamento" in passages[0].text
    assert passages[0].sources == "system,mic"


def test_scanner_does_not_follow_symlinked_day(tmp_path: Path) -> None:
    root = tmp_path / "transcripts"
    outside = tmp_path / "outside"
    outside.mkdir()
    write_transcript(outside)
    root.mkdir()
    (root / "2026-07-30").symlink_to(
        outside / "2026-07-30", target_is_directory=True
    )
    assert iter_transcript_paths(root) == []


def test_a_named_line_keeps_its_source_and_puts_the_name_in_the_passage(
    tmp_path: Path,
) -> None:
    root = tmp_path / "transcripts"
    path = write_transcript(root)
    path.write_text(
        path.read_text(encoding="utf-8").replace(
            "[09:00:00 · system]", "[09:00:00 · system · Ana Ruiz]"
        )
        + "\n[09:02:00 · mic · echo] orçamento\n",
        encoding="utf-8",
    )
    transcript = parse_transcript(path, root)
    assert [(run.source, run.speaker) for run in transcript.runs] == [
        ("system", "Ana Ruiz"),
        ("mic", None),
        ("mic · echo", None),
    ]
    passages = window_transcript(transcript)
    assert passages[0].text.startswith("Ana Ruiz: Vamos revisar")
    assert passages[0].sources == "system,mic,mic · echo"


def test_meeting_title_and_attendees_reach_passage_titles(tmp_path: Path) -> None:
    root = tmp_path / "transcripts"
    path = root / "2026-12-11" / "140500_abcd1234_001.md"
    path.parent.mkdir(parents=True)
    path.write_text(
        """---
session_id: 20261211T140500_abcd1234
chunk_seq: 1
date: 2026-12-11
start_time: 2026-12-11T14:05:00-03:00
end_time: 2026-12-11T14:15:00-03:00
audio_sources:
- microphone
- system
language: pt
huske_version: 0.17.0
meeting_title: 'Weekly: produto & O''Neil'
meeting_id: EVT:2026-12-11T17:00:00Z
meeting_start: '2026-12-11T14:00:00-03:00'
meeting_end: '2026-12-11T14:45:00-03:00'
meeting_attendees:
- Ana Souza
- Bruno Lima
---

# 14:05 - 14:15

[14:05:00 · system] Vamos revisar o roadmap.
""",
        encoding="utf-8",
    )
    transcript = parse_transcript(path, root)
    assert transcript.meeting_title == "Weekly: produto & O'Neil"
    assert transcript.meeting_attendees == ("Ana Souza", "Bruno Lima")
    (passage,) = window_transcript(transcript)
    assert passage.title.endswith("· Weekly: produto & O'Neil (Ana Souza, Bruno Lima)")


def test_transcripts_without_a_meeting_keep_their_titles(tmp_path: Path) -> None:
    root = tmp_path / "transcripts"
    transcript = parse_transcript(write_transcript(root), root)
    assert transcript.meeting_title is None
    assert transcript.meeting_attendees == ()
    (passage,) = window_transcript(transcript)
    assert passage.title == "2026-07-30 09:00-09:10 · system,mic"
