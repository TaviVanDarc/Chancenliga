# 01 – Architektur, Technologien, Schnittstellen

## Gesamtbild

```
 Browser (Handy / PC)
   │  index.html  – eine Datei, reines JavaScript (ES-Module), kein Build, kein Framework
   │  supabase-js v2 (vom CDN jsdelivr geladen)
   ▼
 Supabase-Projekt  czyrvicahqoxoceirvhv
   ├─ Auth        E-Mail + Passwort
   ├─ PostgREST   Lesen: SELECT auf Tabellen/Views (durch RLS geschützt)
   │              Schreiben: ausschließlich RPC-Aufrufe von SQL-Funktionen
   ├─ PostgreSQL  Tabellen, Views, Trigger, ~75 Funktionen (Spielregeln)
   ├─ pg_cron     täglich 20:05 Uhr Berlin: Auswertung fälliger Spieltage
   └─ Storage     öffentlicher Bucket „logos“ für Vereinslogos

 GitHub Pages: Repository TaviVanDarc/Chancenliga, Branch main, Hauptordner
```

Es gibt **keinen eigenen Server**, keine Edge Functions (geprüft: Liste ist leer), keine Paketverwaltung, kein `package.json` und keinen Build-Schritt.

## Technologien

| Bereich | Technik | Version / Hinweis |
|---|---|---|
| Frontend | HTML, CSS, JavaScript (ES2020+, `type="module"`) | eine Datei, ca. 1.570 Zeilen (0.9.2) bzw. 2.000 Zeilen (0.9.7) |
| Supabase-Client | `@supabase/supabase-js@2` per `import()` von `cdn.jsdelivr.net` | nur auf Hauptversion 2 festgelegt, nicht auf eine genaue Version (ausgeliefert z. B. 2.120.0) |
| Schriften | Google Fonts: Barlow, Barlow Condensed, Newsreader | von `fonts.googleapis.com` geladen |
| Datenbank | PostgreSQL **17.12** (Supabase, Free-Tarif, eu-central-1) | Erweiterungen live: `pg_cron` 1.6.4, `pgcrypto` 1.3, `uuid-ossp`, `pg_stat_statements`, `supabase_vault` |
| Hosting | GitHub Pages, `.nojekyll` | Domain `chancenliga.de` vorbereitet, noch nicht aktiv |
| Tests | PostgreSQL 16 lokal, Python 3, Playwright (Chromium) | siehe `06_tests.md`; alle Versionen in `09_externe_bibliotheken.md` |

## Projektstruktur

Siehe Tabelle in der Haupt-`README.md`. Wichtig: GitHub Pages liefert **alles** im Repository öffentlich aus, auch `docs/`, `sql/`, `tests/` und `vorbereitet/`. Deshalb dürfen dort keine Geheimnisse oder personenbezogenen Daten liegen.

## Frontend (`index.html`)

### Aufbau der Datei

1. `<style>` – gesamtes CSS (Variablen, Handy-Layout über Media Queries).
2. `<header id="bar">`, `<main id="app">`, `<div id="toast">` – drei Container; alles andere wird per JavaScript als HTML-Text erzeugt.
3. `<script type="module">` mit diesen Teilen (in dieser Reihenfolge):
   - `CONFIG` – Supabase-URL und Publishable Key (öffentlich).
   - `makeApi()` – kapselt alle Zugriffe auf Supabase in einem Objekt `api` mit `rpc`, `select`, `signIn`, `signUp`, `uploadLogo`, `logoUrl`, `signOut`, `currentUser` (ab 0.9.5 zusätzlich `changePassword`). **Testschnittstelle:** Ist `window.CHANCENLIGA_TEST_API` gesetzt, wird stattdessen dieses Objekt benutzt (so testet `tests/web/flow.py` gegen eine lokale Datenbank).
   - Hilfsfunktionen: `esc()` (HTML-Escaping, wird für **alle** Nutzertexte verwendet), Datumsformatierung in Europe/Berlin (`berlinToIso`, `isoToBerlinLocal`), Vereinsfarben/Wappen (`clubColors`, `crest`, `kontrast`), Spitznamen-Formen (`nickForm`), Logo-Verkleinerung auf 256 px (`prepareLogo`).
   - `loadBase()` – lädt beim Start und nach jeder Aktion die Grunddaten in den globalen Zustand `S` (Profil, Vereine, Saisons, Managernamen, Meister, Derbys).
   - Ansichten `view*()` – jede liefert einen HTML-String. Registriert in `VIEWS`: `zeitung`, `verein` (Mein Verein), `tabelle`, `spieltage`, `historie`, `info`, `updates`, `club` (Vereinsseite), `admin`.
   - `render()` – zeichnet Kopfleiste und aktuelle Ansicht; schützt sich mit einem Zähler gegen veraltete, überholte Antworten.
   - Ereignisbehandlung: ein zentraler `click`-Handler auf `[data-act]`, ein `change`-Handler und ein `submit`-Handler auf `form[data-submit]`. Aktionen laufen über `act(btn, fn, okMsg)`: Knopf sperren → RPC → neu zeichnen → Meldung (Toast).
4. Routing über den URL-Hash (`#zeitung`, `#tabelle`, `#verein-<uuid>` …) in `applyHash()`; `#admin` nur für Admins.

### Zustand im Browser

- Anmeldung: Supabase-Sitzung (von supabase-js im `localStorage` gespeichert).
- `localStorage`: `cl_season` (gewählte Saison), `cl_club` (Admin: „als Verein X handeln“). Zugriffe sind in `try/catch` gekapselt.
- Kein weiterer Zustand; nach jeder Aktion wird neu vom Server geladen.

### Admin „als Verein handeln“

Der Admin kann in der Oberfläche einen Verein wählen. Alle Manager-Funktionen (`submit_chances`, `my_budget` …) haben einen optionalen Parameter `p_club`. Die Datenbankfunktion `_resolve_club(p_club)` erlaubt einen fremden Verein nur, wenn `is_admin()` wahr ist; sonst gilt der eigene Verein (`clubs.manager_id = auth.uid()`).

### Ab 0.9.5 zusätzlich (in `vorbereitet/`)

- Handy-Menü (☰), Verwaltung mit Untermenü, Zeitungsarchiv mit Doppelspieltagen, Kommentare, Passwort ändern/setzen.
- **Web-App (PWA):** `manifest.webmanifest`, `sw.js` (Service Worker, nur „network first“ für eigene GET-Anfragen, Cache `chancenliga-v1` als Offline-Rückfall), Symbole aus `/icons/`. Die Seite registriert den Service Worker beim `load`, außer im Testmodus. Menüpunkt „App installieren“ nutzt `beforeinstallprompt` (Android/Chrome) oder zeigt eine Anleitung (iPhone).
- **[ungeprüft]** Verhalten des Service Workers nach dem Domainwechsel wurde nicht getestet (siehe `07_betrieb.md`).

## Schnittstellen

### Lesen (direktes SELECT über PostgREST)

Das Frontend liest diese Tabellen/Views direkt (Spalten siehe Code, Rechte siehe RLS in `02_datenbank.md`):
`profiles`, `clubs`, `seasons`, `season_clubs`, `matchdays`, `matches`, `submissions`, `budget_ledger`, `change_log`, `club_derbies`, `match_reports`, `season_reports`, `v_club_managers`, `v_news`, `v_submission_status`.

### Schreiben und berechnete Daten (RPC)

Live (0.9.2) ruft das Frontend 31 Funktionen auf:

| Bereich | Funktionen |
|---|---|
| Manager | `submit_chances`, `delete_submission`, `my_budget`, `create_my_club`, `set_club_logo`, `set_club_nick`, `register_club`, `request_reentry`, `vote_poll` |
| Anzeige | `league_table`, `eternal_table`, `champions`, `polls_feed` |
| Admin | `admin_create_season`, `admin_generate_schedule`, `admin_start_season`, `admin_finish_season`, `admin_evaluate_matchday`, `admin_move_matchday`, `admin_correct_result`, `admin_set_max_per_week`, `admin_create_club`, `admin_update_club`, `admin_assign_manager`, `admin_set_club_ai`, `admin_set_derbies`, `admin_confirm_reentry`, `admin_save_news`, `admin_delete_news`, `admin_save_poll`, `admin_delete_poll` |

Der Stand 0.9.7 (live seit 18.12.2026) ruft 50 Funktionen auf (neu u. a. `comments_list`, `add_comment`, `delete_comment`, `league_table_at`, `admin_members`, `admin_set_password`, `my_interviews`, `answer_interview`, `answer_meistertipp`, `meistertipp_result` und die `admin_iv_*`-Funktionen). Die vollständige Liste mit Signaturen steht in `referenz/`.

Fehler: Jede Regelverletzung ist eine PostgreSQL-Exception mit deutschem, für Nutzer gedachtem Text. Das Frontend zeigt `error.message` unverändert im Toast an. **Fehlertexte sind deshalb Teil der Oberfläche.**

### Auth

- Registrierung `signUp(email, password, {display_name})`. Der Trigger `on_auth_user_created` auf `auth.users` legt per `handle_new_user()` eine Zeile in `profiles` an.
- Admin ist, wer `profiles.is_admin = true` hat. Das wird nur per SQL gesetzt (siehe Ende von `chancenliga_01_schema.sql`).
- **[ungeprüft]** Auth-Einstellungen im Supabase-Dashboard (z. B. ob E-Mail-Bestätigung verlangt wird, Site-URL, Redirect-URLs, Mail-Versand) sind per SQL nicht lesbar und wurden nicht geprüft. Das Frontend behandelt den Fall „E-Mail nicht bestätigt“ mit einer eigenen Meldung.

### Storage

Bucket `logos`: öffentlich lesbar, höchstens 1 MB, nur `image/png` und `image/jpeg`. Hochladen (nur INSERT) darf der Admin oder der Manager in den Ordner seines Vereins (`<club_id>/logo-<zeitstempel>.png|jpg`). Danach speichert `set_club_logo` den Pfad in `clubs.logo_path`. Alte Logo-Dateien werden nicht gelöscht.

## Datenflüsse

**Seitenstart:** Sitzung prüfen → `loadBase()` → Hash auswerten → `render()` → Ansicht lädt ihre eigenen Daten (z. B. `league_table`, `matches`, `v_news`).

**Chancen abgeben:** Formular → `submit_chances(p_match, p_chances, p_club)` → Funktion prüft Saisonstatus, Rechte, Deadline, Inaktivität, verfügbares Budget (mit Zeilensperre pro Verein) → Zeile in `submissions` (Reservierung) → Trigger `budget_check` prüft erneut → neu laden.

**Auswertung (täglich):** pg_cron ruft um 18:05 und 19:05 UTC `_cron_evaluate()`; diese arbeitet nur, wenn es in Berlin gerade 20 Uhr ist (Sommer-/Winterzeit). Für jeden fälligen Spieltag laufender Saisons: `admin_evaluate_matchday` (KI-Abgaben, Versäumnisse, Strafen, Inaktivität, Tore, Budgetbuchung „verbrauch“, `evaluated_at`) → Trigger `matchday_reports` erzeugt Spielberichte und räumt abgelaufene Meldungen/Umfragen auf. Alle Spieltage eines Abends laufen in **einer** Transaktion des Cron-Aufrufs (jeder Spieltag in einem eigenen Ausnahmeblock), deshalb haben sie dasselbe `evaluated_at`. Das Zeitungsarchiv ab 0.9.5 nutzt das, um Doppelspieltage zusammenzufassen.

**Saisonende:** `admin_finish_season` → Status `beendet` → Trigger `season_report` erzeugt den Meisterbericht; Anmeldephase für die nächste Saison beginnt.
