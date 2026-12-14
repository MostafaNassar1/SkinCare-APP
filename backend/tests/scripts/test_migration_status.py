"""The start script's check: database migrations versus the code's."""

from alembic.config import Config
from alembic.script import ScriptDirectory

from app.scripts import migration_status
from app.scripts.migration_status import BEHIND, UNKNOWN, UP_TO_DATE, compare

SCRIPT = ScriptDirectory.from_config(Config(str(migration_status.ALEMBIC_INI)))
HEAD = SCRIPT.get_current_head()
PREVIOUS = SCRIPT.get_revision(HEAD).down_revision


def test_a_database_at_the_head_is_up_to_date():
    assert compare(SCRIPT, {HEAD}).code == UP_TO_DATE


def test_a_database_one_migration_behind_lists_what_the_code_adds():
    status = compare(SCRIPT, {PREVIOUS})

    assert status.code == BEHIND
    assert status.pending == (HEAD,)


def test_an_empty_database_needs_every_migration_in_order():
    status = compare(SCRIPT, set())

    assert status.code == BEHIND
    assert status.pending[0] == "0001"
    assert status.pending[-1] == HEAD
    assert len(status.pending) == len(list(SCRIPT.walk_revisions()))


def test_a_database_newer_than_the_code_is_never_started_on():
    # e.g. a feature branch added migration 0099 to it, then main was checked out
    assert compare(SCRIPT, {"0099_from_another_branch"}).code == UNKNOWN


def test_the_test_database_is_up_to_date(capsys):
    # the test database is built with `alembic upgrade head` at the start of each run
    assert migration_status.main() == UP_TO_DATE
    assert "up to date" in capsys.readouterr().out
