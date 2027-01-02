# SkinCare admin website

React + TypeScript + Vite, Mantine components, React Router and TanStack Query. The design of every page is approved
(Phase 7 Step 1). Vercel hosts these pages; the data comes from the backend on the laptop, through ngrok.

```
cd admin
npm install
npm run dev        # http://localhost:5173, talks to the development backend on http://127.0.0.1:8000
npm run lint
npm run typecheck
npm test
npm run build
```

Tests say "failed to find the current suite"? The folder was opened as `c:\...`: open it as `C:\...` (Vitest on Windows).

The backend refuses browsers by default. For `npm run dev`, add this line to `backend/.env` and restart the backend:

```
CORS_ORIGINS=["http://localhost:5173"]
```

The website is https://skincare-admin-nine.vercel.app (Vercel project root: `admin/`). The production backend must list
exactly that address in its own `CORS_ORIGINS`; the other addresses Vercel makes for each build are refused on purpose.

To test a branch online before merging: Vercel → Settings → Environments → Production → set the branch, push a commit,
test on the main address, then set the branch back to `main`.

- `VITE_API_BASE_URL` changes the backend address (default: the laptop in development, the ngrok address in a build).
  Everything named `VITE_...` ends up in the public JavaScript: never put a secret there.
- Session (`src/auth/session.ts`): access token in memory, refresh token in `sessionStorage` (this tab only). Pages ask
  through `session.request(...)`; it renews the token once for all requests and logs out only when the server ends the session.
  Duplicating a tab copies the token, and using it twice ends the session in both tabs (safe, but log in again).
- A new page: add it to `src/routes.tsx` and to the menu in `src/components/Shell.tsx`; its audit texts go in
  `src/pages/auditText.ts`.
- Lists: `components/ListTable.tsx`. Below `minWidth` each row becomes a card: give every cell a `data-label`, the last one
  `className="actions"`. Two fields side by side: `className="pair"`; the filters above a list: `className="filters"`.
- Lists and forms: reuse `api/useChange.ts` (sends a change, then re-reads the lists and the audit log) and
  `components/Pager.tsx`. Give every form `noValidate`, or the browser's own pop-up hides our messages.
- Users (`api/useUsers.ts`): the server searches and cuts the pages, and sends account data only. A new field about a user
  must be in the privacy notice first (a backend test checks it).
- A change that can pause users' routines: the server answers 409 `confirmation_needed` first; show it with
  `components/SafetyQuestion.tsx`, then send the same change again with `confirm`.
- A page with a form that can be left half-filled: `components/LeaveQuestion.tsx` asks before the changes are lost.
- Every request sends `ngrok-skip-browser-warning`, or ngrok answers with its own warning page.
- `vercel.json` holds the security headers. Its `connect-src` must name the backend's address.
- `react-router` 7 and `jsdom` 29 on purpose: the next versions need Node 22.22, the laptop has 22.19.
- Fonts: Figtree and Lora (SIL Open Font Licence, texts in `public/fonts/`). Photo: see `mobile/assets/photos/CREDITS.md`.
