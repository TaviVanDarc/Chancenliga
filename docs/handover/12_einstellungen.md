# 12 – Einstellungen außerhalb des Quellcodes

Alles, was nicht in diesem Repository steht und bei einem Neuaufbau oder Umzug von Hand gesetzt werden muss. Spalte *Geprüft*: ✅ am 16.12.2026 gelesen · ❓ nicht lesbar, vom Projektinhaber im Dashboard zu prüfen.

## Supabase – Projekt

| Einstellung | Wert | Wo | Geprüft |
|---|---|---|---|
| Projektname / Referenz | ChancenLiga / `czyrvicahqoxoceirvhv` | Project Settings → General | ✅ |
| Organisation, Tarif | „ChancenLiga“, **Free** | Organization → Billing | ✅ |
| Region | eu-central-1 (Frankfurt) | General | ✅ |
| PostgreSQL | 17.12 | Settings → Infrastructure | ✅ |
| Automatische Sicherungen | keine (Free-Tarif) | Database → Backups | ✅ (laut Tarif) |
| Pausieren bei Inaktivität | gilt im Free-Tarif | – | ✅ (laut Supabase-Doku) |

## Supabase – API und Schlüssel

| Einstellung | Wert | Wo | Geprüft |
|---|---|---|---|
| Projekt-URL | `https://czyrvicahqoxoceirvhv.supabase.co` | Settings → Data API | ✅ |
| Publishable Key | steht in `index.html` (öffentlich) | Settings → API Keys | ✅ |
| Secret-/`service_role`-Key | existiert, wird **nirgends** verwendet, nie weitergeben | Settings → API Keys | ❓ |
| Freigegebene Schemas der Data API | erwartet: `public` (und Supabase-Standard `graphql_public`); das Frontend nutzt nur `public` | Settings → Data API | ❓ |
| Zeitlimits | `anon` 3 s, `authenticated` 8 s, `authenticator` 8 s Statement- und Lock-Timeout (Supabase-Standard) | Rollen-Einstellungen | ✅ |
| Datenbank-Passwort | nur beim Projektinhaber; für Sicherungen nötig | Database → Settings | ❓ |

## Supabase – Authentifizierung

Per SQL nicht lesbar. Bitte im Dashboard prüfen und hier nachtragen:

| Einstellung | Erwartung / Hinweis | Wo | Geprüft |
|---|---|---|---|
| Anbieter | nur E-Mail + Passwort (das Frontend bietet nichts anderes an) | Authentication → Sign In / Providers | ❓ |
| E-Mail-Bestätigung („Confirm email“) | unbekannt; das Frontend kann beides (zeigt bei unbestätigter Mail einen Hinweis) | Providers → Email | ❓ |
| Mindestlänge Passwort | Frontend und `admin_set_password` verlangen 6 Zeichen; die Supabase-Einstellung sollte nicht höher sein | Providers → Email | ❓ |
| Site URL | `https://chancenliga.de` (seit 16.12.2026) | Authentication → URL Configuration | ✅ (Bildschirmfoto) |
| Redirect URLs | `https://chancenliga.de/**`, `https://www.chancenliga.de/**`, `https://tavivandarc.github.io/Chancenliga/**` | URL Configuration | ✅ (Bildschirmfoto) |
| E-Mail-Versand | Supabase-eigener Versand (kein eigenes SMTP eingerichtet, soweit bekannt); stark ratenbegrenzt | Authentication → Emails / SMTP | ❓ |
| E-Mail-Vorlagen | unbekannt, ob angepasst (Sprache!) | Authentication → Emails | ❓ |
| Neue Registrierungen erlaubt | ja (Spieler registrieren sich selbst) | Sign In / Providers | ❓ |

## Supabase – Datenbank-Einstellungen außerhalb der Migrationen

| Einstellung | Wert | Geprüft |
|---|---|---|
| Event-Trigger `ensure_rls` → `public.rls_auto_enable()` | schaltet RLS bei jeder neuen Tabelle in `public` automatisch ein (Supabase-Projektoption) | ✅ |
| Event-Trigger von Supabase (`issue_pg_cron_access`, `issue_pg_graphql_access`, `issue_pg_net_access`, `pgrst_ddl_watch`, `pgrst_drop_watch`, `issue_graphql_placeholder`) | Plattform-Standard, nicht anfassen | ✅ |
| Zeitzone der Datenbank | `UTC`; pg_cron rechnet in `GMT` (daher Zeitplan in UTC, Funktion prüft Berlin selbst) | ✅ |
| Publication `supabase_realtime` | vorhanden (Standard), von der Chancenliga nicht genutzt | ✅ |
| Cron-Job | `chancenliga_auswertung`, `5 18,19 * * *`, Datenbank `postgres`, Benutzer `postgres` | ✅ (auch in Migration 13) |
| Storage-Bucket `logos` | öffentlich, 1 MB, `image/png`, `image/jpeg` | ✅ (auch in Migration 06) |
| Edge Functions | keine (ab 0.9.7: `push-senden`, JWT-Prüfung aus, Secrets `PUSH_SECRET`, `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`) | ✅ |
| Vault (ab 0.9.7) | `push_secret`, `push_url` | – |
| Erweiterung pg_net (ab 0.9.7) | wird von Migration 18 angelegt | – |
| Realtime, Webhooks, Branches | nicht genutzt | Edge Functions ✅, Rest ❓ |

## GitHub

| Einstellung | Wert | Wo | Geprüft |
|---|---|---|---|
| Repository | `TaviVanDarc/Chancenliga`, **öffentlich**, Standard-Branch `main` | Repository → Settings | ✅ |
| GitHub Pages | aktiv; Quelle: Branch `main`, Ordner `/` (root) | Settings → Pages | 🟡 aktiv ✅, Quelle aus dem Verhalten geschlossen, Einstellungsseite für die verwendete Schnittstelle gesperrt |
| Jekyll | aus (Datei `.nojekyll`) | Repository | ✅ |
| Custom domain | `chancenliga.de` (Datei `CNAME` im Hauptordner, seit 16.12.2026) | Settings → Pages | ✅ |
| Enforce HTTPS | heute über `github.io` automatisch; nach Domainumzug einschalten | Settings → Pages | ❓ |
| Verifizierte Domain | `chancenliga.de`, verifiziert im **Konto** (nicht im Repository) | Profil → Settings → Pages | ✅ (Bildschirmfoto des Projektinhabers) |
| GitHub Actions, Branch-Schutz | keine Workflows im Repository; Branch-Schutz ❓ | – | Workflows ✅ |

## Domain (INWX)

| Einstellung | Wert | Geprüft |
|---|---|---|
| Registrar | INWX, Inhaber der Projektinhaber, Laufzeit 1 Jahr ab 15.12.2026 | ✅ (Bestätigungsmail) |
| Nameserver | `ns.inwx.de`, `ns2.inwx.de`, `ns3.inwx.eu` | ✅ |
| A (`@`) | `185.199.108.153`, `185.199.109.153`, `185.199.110.153`, `185.199.111.153` | ✅ |
| AAAA (`@`) | `2606:50c0:8000::153`, `2606:50c0:8001::153`, `2606:50c0:8002::153`, `2606:50c0:8003::153` | ✅ |
| CNAME `www` | `tavivandarc.github.io` | ✅ |
| TXT `_github-pages-challenge-tavivandarc` | Verifizierungscode von GitHub | ✅ |
| MX / Mail | keine (für späteren Mailversand z. B. mit Resend kommen SPF/DKIM-Einträge dazu) | ✅ |
| Verlängerung | jährlich, automatisch? | ❓ |

## Zugänge

Alle Zugänge (Supabase, GitHub, INWX) liegen beim Projektinhaber. Für die Weiterentwicklung braucht ein neuer Entwickler mindestens Schreibrecht auf das Repository und Zugriff auf das Supabase-Projekt (SQL-Editor). Schlüssel und Passwörter gehören nicht in dieses Repository.
