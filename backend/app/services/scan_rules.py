"""From what the photo models found to the concerns of a scan (rules chosen on validation faces,
Phase 3 Step 5.4; the tables are in ml/DATASETS.md).

- A spot wider than 13% of the face is not a pimple (an ear, a nostril).
- Acne = at least 3 spots sure enough to be drawn, anywhere on the face. Fewer are still shown on
  the photo but are not called acne. Its level comes from every counted spot, also the faint ones.
- Whiteheads / pustules = acne and at least 2 drawn spots of that type with a sure type. Their level
  is the acne level, never above moderate (no expert labels exist for their own levels).
- Wrinkles: the frozen limits (no severe level).
"""

from dataclasses import dataclass

from app.services.skin_ai import pimples
from app.services.skin_ai.analyzer import Analysis, Spot

MAX_SPOT_SIZE = 0.13  # of the face width
MIN_ACNE_SPOTS = 3
MIN_TYPE_SPOTS = 2
MIN_TYPE_CONFIDENCE = 0.6
TYPE_CONCERNS = {"whitehead": "whiteheads", "pustule": "pustules"}  # papules are just acne


@dataclass(frozen=True)
class FoundConcern:
    severity: str
    confidence: float


def real_spots(analysis: Analysis) -> list[Spot]:
    limit = MAX_SPOT_SIZE * analysis.face.width
    return [s for s in analysis.spots if max(s.box[2] - s.box[0], s.box[3] - s.box[1]) <= limit]


def sure_type(spot: Spot) -> str | None:
    """The type to show with a spot; papules are right too rarely (about 6 in 10) to be named."""
    sure = spot.type in TYPE_CONCERNS and spot.type_confidence >= MIN_TYPE_CONFIDENCE
    return spot.type if sure else None


def find_concerns(analysis: Analysis, pimple_settings: dict) -> dict[str, FoundConcern]:
    """concern name -> how severe and how sure; empty = no visible concern in the photo."""
    found: dict[str, FoundConcern] = {}
    spots = real_spots(analysis)
    drawn = [s for s in spots if s.shown]
    if len(drawn) >= MIN_ACNE_SPOTS:
        level = pimples.grade(len(spots), pimple_settings)
        found["acne"] = FoundConcern(level, _mean([s.confidence for s in drawn]))
        for spot_type, concern in TYPE_CONCERNS.items():
            sure = [s.type_confidence for s in drawn if sure_type(s) == spot_type]
            if len(sure) >= MIN_TYPE_SPOTS:
                type_level = "mild" if level == "mild" else "moderate"
                found[concern] = FoundConcern(type_level, _mean(sure))
    if analysis.wrinkle_level is not None:
        found["wrinkles"] = FoundConcern(analysis.wrinkle_level, analysis.wrinkle_confidence)
    return found


def _mean(values: list[float]) -> float:
    return sum(values) / len(values)
