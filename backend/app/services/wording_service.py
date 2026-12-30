"""Words the app never says to users, checked in the texts admins write (tips, badges).

The app talks about visible concerns: it never names a disease or a medicine, and never promises a
cure. A short list catches the slip of a hurried admin; it does not replace reading the text.
"""

import re

from app.core.exceptions import AppError

FORBIDDEN = re.compile(
    r"\b(diseases?|diagnos\w*|cur(?:e|es|ed|ing)|heal(?:s|ed|ing)?|treat(?:s|ed)? your|"
    r"medicines?|medications?|prescri\w*|healthy skin|guarantee\w*|acne-free|clear skin|"
    r"adapalene|tretinoin|isotretinoin|benzoyl peroxide|hydroquinone|antibiotics?|"
    r"(?:hydro)?cortisones?)\b",
    re.IGNORECASE,
)


def check(*texts: str | None) -> None:
    for text in texts:
        found = FORBIDDEN.search(text or "")
        if found:
            raise AppError(
                422,
                "wording_not_allowed",
                f"The app never says “{found.group(0)}” to users: it names no disease or medicine "
                "and promises no cure",
                {"words": found.group(0)},
            )
