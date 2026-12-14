"""Does the database match the code's migrations? Used by deploy/start-production.ps1.

    python -m app.scripts.migration_status

Exit codes: 0 = up to date, 10 = the code has migrations the database lacks (upgrade after a backup),
20 = the database has a revision this code does not know (it is NEWER than the code, e.g. another
branch is checked out): never start old code on it.
"""

import sys
from dataclasses import dataclass
from pathlib import Path

from alembic.config import Config
from alembic.runtime.migration import MigrationContext
from alembic.script import ScriptDirectory
from alembic.util.exc import CommandError

from app.db.session import engine

ALEMBIC_INI = Path(__file__).resolve().parents[2] / "alembic.ini"

UP_TO_DATE, BEHIND, UNKNOWN = 0, 10, 20


@dataclass(frozen=True)
class Status:
    code: int
    current: tuple[str, ...]
    pending: tuple[str, ...]  # revisions the code has and the database lacks (oldest first)


def compare(script: ScriptDirectory, current: set[str]) -> Status:
    heads = set(script.get_heads())
    known = tuple(sorted(current))
    if current == heads:
        return Status(UP_TO_DATE, known, ())
    for revision in current:
        try:
            script.get_revision(revision)
        except CommandError:
            return Status(UNKNOWN, known, ())
    # every revision between the database's and the heads, oldest first
    lower = next(iter(current)) if len(current) == 1 else "base"
    try:
        steps = [r.revision for r in script.iterate_revisions("heads", lower)]
    except CommandError:
        return Status(UNKNOWN, known, ())
    pending = tuple(r for r in reversed(steps) if r not in current)
    return Status(BEHIND, known, pending)


def main() -> int:
    script = ScriptDirectory.from_config(Config(str(ALEMBIC_INI)))
    with engine.connect() as connection:
        current = set(MigrationContext.configure(connection).get_current_heads())
    status = compare(script, current)
    database = ", ".join(status.current) or "empty"
    if status.code == UP_TO_DATE:
        print(f"up to date ({database})")
    elif status.code == BEHIND:
        print(f"database at {database}; the code adds: {', '.join(status.pending)}")
    else:
        print(f"database at {database}, which this code does not know: it is newer than the code")
    return status.code


if __name__ == "__main__":
    sys.exit(main())
