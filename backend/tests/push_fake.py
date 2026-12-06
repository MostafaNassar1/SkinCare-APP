"""A fake Firebase Cloud Messaging sender for tests: nothing ever reaches Google."""

from dataclasses import dataclass, field

from app.services.push_service import Outcome, Push


@dataclass
class FakeFcm:
    sent: list[tuple[str, Push]] = field(default_factory=list)  # (phone token, push)
    dead: set[str] = field(default_factory=set)  # phones Google "no longer knows"
    failing: set[str] = field(default_factory=set)  # phones whose push fails (e.g. Google busy)
    before_send: list = field(default_factory=list)  # callbacks run before each push (checks)

    def send_one(self, token: str, push: Push) -> Outcome:
        for check in self.before_send:
            check(token, push)
        if token in self.dead:
            return "dead"
        if token in self.failing:
            return "failed"
        self.sent.append((token, push))
        return "sent"
