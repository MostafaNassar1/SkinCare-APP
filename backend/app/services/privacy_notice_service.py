"""The privacy notice of the whole app (decided 2026-12-04: written in Phase 6 with the scan consent,
saying what each piece of data is used for). Served by GET /privacy-notice, so the app hard-codes
none of it and a correction needs no new app version. Approved by the student 2026-12-14
(no contact line: the student's decision); version 2 (what admins see) approved 2027-01-01.

Keep it TRUE: every sentence must match what the code does (the tests check a few of them).
"""

from dataclasses import dataclass
from datetime import date

VERSION = 2
UPDATED_ON = date(2027, 1, 1)


@dataclass(frozen=True)
class Section:
    id: str  # stable, for the app's list keys
    title: str
    points: tuple[str, ...]


SECTIONS: tuple[Section, ...] = (
    Section(
        "who",
        "Who we are",
        (
            "SkinCare is a final year project at IUL University, built by one student. It is a "
            "test app, not a commercial service, and it is not a medical app.",
        ),
    ),
    Section(
        "what",
        "What we keep, and why",
        (
            "Your account: your name and email, to log you in and send you codes. Your password "
            "is never stored, only a scrambled form of it. With Google sign-in we keep your "
            "Google account number.",
            "Your profile and skin quiz answers, including pregnancy and allergies: to choose "
            "products that are safe for you.",
            "Your location, rounded to about 1 km, only if you share it: for the daily skin "
            "forecast and the nearest pharmacies.",
            "Your routine, ticks, streaks and badges: to show your progress.",
            "The appointments and events you add: to remind you of them.",
            "Your phone's notification address: to send you reminders.",
            "Your face photos and scan results, only after you agree before your first scan: to "
            "point out visible concerns and show your progress.",
        ),
    ),
    Section(
        "admins",  # the admin website must never show more than this says
        "What our admins can see",
        (
            "Your name, email, sign-up date, whether you signed up with email or Google, whether "
            "your email is confirmed, whether your account is active, and how many scans you made.",
            "The names of products you type yourself, without your name.",
            "Totals about all users, never about one person.",
            "They cannot open your photos, scan results, pregnancy, allergies or notes on the "
            "admin website.",
        ),
    ),
    Section(
        "others",
        "Services that handle your data",
        (
            "Cloudinary stores the face photos privately and the product pictures.",
            "Google: Firebase delivers notifications, Gmail sends our emails, and Google checks "
            "your Google sign-in.",
            "Open-Meteo gives the weather for your rounded location, without your name.",
            "OpenStreetMap draws the map: your phone asks it for map pictures directly.",
            "ngrok connects the app to our server: everything you send passes through it.",
        ),
    ),
    Section(
        "never",
        "What we never do",
        (
            "No ads, and your data is never sold or shared for marketing.",
            "Your photos are never used to train the AI.",
            "The app never diagnoses a disease or recommends medicine.",
        ),
    ),
    Section(
        "keep",
        "How long we keep it",
        (
            "Until you delete it. Deleting a scan deletes its photo, and deleting your account "
            "deletes everything at once.",
            "The names of products you typed stay on our list without any link to you.",
            "Older backups may still contain a deleted account until newer ones replace them.",
            "An account whose email was never confirmed is deleted after 24 hours.",
            "If an admin disables your account, its data is kept, and you cannot delete it "
            "yourself until the account is enabled again.",
        ),
    ),
    Section(
        "choices",
        "Your choices",
        (
            "Change your profile, allergies, location and reminders in the app at any time.",
            "Delete any scan, or withdraw your agreement to the scan in your profile.",
            "Delete your account from your profile.",
        ),
    ),
    Section(
        "security",
        "Keeping it safe",
        (
            "The app only talks to the server over an encrypted connection.",
            "A link to one of your photos works for 10 minutes only.",
            "Backups of the database stay on the developer's computer.",
        ),
    ),
)
