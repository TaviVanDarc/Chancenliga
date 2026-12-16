# Datenbankschema – Live-Stand (0.9.2, Migrationen 01–15)

Automatisch erzeugt aus einer lokalen Datenbank, die mit den Migrationen aufgebaut wurde. Nicht von Hand bearbeiten, sondern neu erzeugen (siehe `docs/handover/06_tests.md`).

## Tabellen

### `ai_plans`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| season_id | uuid | nein |  |
| club_id | uuid | nein |  |
| plan | text | nein |  |

Bedingungen:

- `CHECK ((plan = ANY (ARRAY['gleichmaessig'::text, 'heimstark'::text, 'spaetzuender'::text, 'launisch'::text])))`
- `FOREIGN KEY (club_id) REFERENCES clubs(id)`
- `FOREIGN KEY (season_id) REFERENCES seasons(id)`
- `PRIMARY KEY (season_id, club_id)`

Indizes:

- `CREATE UNIQUE INDEX ai_plans_pkey ON public.ai_plans USING btree (season_id, club_id)`

RLS-Policies: keine (Zugriff nur über SECURITY-DEFINER-Funktionen).

### `budget_ledger`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | bigint | nein |  |
| season_id | uuid | nein |  |
| club_id | uuid | nein |  |
| match_id | uuid | ja |  |
| kind | text | nein |  |
| amount | integer | nein |  |
| reason | text | nein |  |
| created_at | timestamp with time zone | nein | `now()` |
| created_by | uuid | ja |  |

Bedingungen:

- `CHECK ((((kind = ANY (ARRAY['start'::text, 'bonus'::text])) AND (amount > 0)) OR ((kind = ANY (ARRAY['verbrauch'::text, 'strafe'::text])) AND (amount <= 0)) OR ((kind = 'korrektur'::text) AND (amount <> 0))))`
- `CHECK ((kind = ANY (ARRAY['start'::text, 'bonus'::text, 'verbrauch'::text, 'strafe'::text, 'korrektur'::text])))`
- `FOREIGN KEY (club_id) REFERENCES clubs(id)`
- `FOREIGN KEY (created_by) REFERENCES profiles(user_id)`
- `FOREIGN KEY (match_id) REFERENCES matches(id)`
- `FOREIGN KEY (season_id) REFERENCES seasons(id)`
- `PRIMARY KEY (id)`

Indizes:

- `CREATE UNIQUE INDEX budget_ledger_pkey ON public.budget_ledger USING btree (id)`
- `CREATE INDEX budget_ledger_season_id_club_id_idx ON public.budget_ledger USING btree (season_id, club_id)`

Trigger:

- `CREATE TRIGGER no_delete BEFORE DELETE ON public.budget_ledger FOR EACH ROW EXECUTE FUNCTION forbid_delete()`
- `CREATE TRIGGER no_update BEFORE UPDATE ON public.budget_ledger FOR EACH ROW EXECUTE FUNCTION forbid_update()`

RLS-Policies:

- **read_ledger** (SELECT, {authenticated}): `(is_admin() OR (club_id IN ( SELECT my_club_ids() AS my_club_ids)))`

### `change_log`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | bigint | nein |  |
| at | timestamp with time zone | nein | `now()` |
| user_id | uuid | ja |  |
| action | text | nein |  |
| reason | text | nein |  |
| old_values | jsonb | ja |  |
| new_values | jsonb | ja |  |

Bedingungen:

- `FOREIGN KEY (user_id) REFERENCES profiles(user_id)`
- `PRIMARY KEY (id)`

Indizes:

- `CREATE UNIQUE INDEX change_log_pkey ON public.change_log USING btree (id)`

Trigger:

- `CREATE TRIGGER no_delete BEFORE DELETE ON public.change_log FOR EACH ROW EXECUTE FUNCTION forbid_delete()`
- `CREATE TRIGGER no_update BEFORE UPDATE ON public.change_log FOR EACH ROW EXECUTE FUNCTION forbid_update()`

RLS-Policies:

- **read_log** (SELECT, {authenticated}): `is_admin()`

### `club_derbies`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| club_id | uuid | nein |  |
| rival_id | uuid | nein |  |
| rank | integer | nein |  |

Bedingungen:

- `CHECK ((club_id <> rival_id))`
- `CHECK ((rank = ANY (ARRAY[1, 2])))`
- `FOREIGN KEY (club_id) REFERENCES clubs(id)`
- `FOREIGN KEY (rival_id) REFERENCES clubs(id)`
- `PRIMARY KEY (club_id, rank)`
- `UNIQUE (club_id, rival_id)`

Indizes:

- `CREATE UNIQUE INDEX club_derbies_club_id_rival_id_key ON public.club_derbies USING btree (club_id, rival_id)`
- `CREATE UNIQUE INDEX club_derbies_pkey ON public.club_derbies USING btree (club_id, rank)`

RLS-Policies:

- **read_derbies** (SELECT, {authenticated}): `true`

### `clubs`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | uuid | nein | `gen_random_uuid()` |
| short_name | text | nein |  |
| name | text | nein |  |
| manager_id | uuid | ja |  |
| created_at | timestamp with time zone | nein | `now()` |
| colors | _text | ja |  |
| logo_path | text | ja |  |
| nick | text | ja |  |
| nick_genus | text | ja |  |
| registered | boolean | nein | `false` |
| is_ai | boolean | nein | `false` |

Bedingungen:

- `CHECK ((((nick IS NULL) AND (nick_genus IS NULL)) OR (((char_length(btrim(nick)) >= 2) AND (char_length(btrim(nick)) <= 30)) AND (nick_genus = ANY (ARRAY['m'::text, 'f'::text, 'n'::text, 'pl'::text])))))`
- `CHECK ((short_name ~ '^[A-Z0-9ÄÖÜ]{2,5}$'::text))`
- `FOREIGN KEY (manager_id) REFERENCES profiles(user_id)`
- `PRIMARY KEY (id)`
- `UNIQUE (manager_id)`
- `UNIQUE (short_name)`

Indizes:

- `CREATE UNIQUE INDEX clubs_manager_id_key ON public.clubs USING btree (manager_id)`
- `CREATE UNIQUE INDEX clubs_name_unique ON public.clubs USING btree (lower(btrim(name)))`
- `CREATE UNIQUE INDEX clubs_pkey ON public.clubs USING btree (id)`
- `CREATE UNIQUE INDEX clubs_short_name_key ON public.clubs USING btree (short_name)`

Trigger:

- `CREATE TRIGGER no_delete BEFORE DELETE ON public.clubs FOR EACH ROW EXECUTE FUNCTION forbid_delete()`

RLS-Policies:

- **read_clubs** (SELECT, {authenticated}): `true`

### `match_reports`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| match_id | uuid | nein |  |
| matchday_id | uuid | nein |  |
| season_id | uuid | nein |  |
| category | text | nein |  |
| weight | integer | nein |  |
| headline | text | nein |  |
| body | text | nein |  |
| created_at | timestamp with time zone | nein | `now()` |

Bedingungen:

- `FOREIGN KEY (match_id) REFERENCES matches(id)`
- `FOREIGN KEY (matchday_id) REFERENCES matchdays(id)`
- `FOREIGN KEY (season_id) REFERENCES seasons(id)`
- `PRIMARY KEY (match_id)`

Indizes:

- `CREATE INDEX match_reports_md ON public.match_reports USING btree (matchday_id)`
- `CREATE UNIQUE INDEX match_reports_pkey ON public.match_reports USING btree (match_id)`

RLS-Policies:

- **read_reports** (SELECT, {authenticated}): `true`

### `matchdays`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | uuid | nein | `gen_random_uuid()` |
| season_id | uuid | nein |  |
| number | integer | nein |  |
| round | text | nein |  |
| deadline | timestamp with time zone | nein |  |
| evaluated_at | timestamp with time zone | ja |  |

Bedingungen:

- `CHECK ((number > 0))`
- `CHECK ((round = ANY (ARRAY['hin'::text, 'rueck'::text])))`
- `FOREIGN KEY (season_id) REFERENCES seasons(id)`
- `PRIMARY KEY (id)`
- `UNIQUE (season_id, number)`

Indizes:

- `CREATE UNIQUE INDEX matchdays_pkey ON public.matchdays USING btree (id)`
- `CREATE UNIQUE INDEX matchdays_season_id_number_key ON public.matchdays USING btree (season_id, number)`

Trigger:

- `CREATE TRIGGER matchday_reports AFTER UPDATE OF evaluated_at ON public.matchdays FOR EACH ROW WHEN (((old.evaluated_at IS NULL) AND (new.evaluated_at IS NOT NULL))) EXECUTE FUNCTION _trg_reports()`
- `CREATE TRIGGER no_delete BEFORE DELETE ON public.matchdays FOR EACH ROW EXECUTE FUNCTION forbid_delete()`

RLS-Policies:

- **read_matchdays** (SELECT, {authenticated}): `true`

### `matches`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | uuid | nein | `gen_random_uuid()` |
| matchday_id | uuid | nein |  |
| home_club_id | uuid | nein |  |
| away_club_id | uuid | nein |  |
| home_goals | integer | ja |  |
| away_goals | integer | ja |  |
| home_missed | boolean | ja |  |
| away_missed | boolean | ja |  |

Bedingungen:

- `CHECK ((away_goals >= 0))`
- `CHECK ((home_club_id <> away_club_id))`
- `CHECK (((home_goals IS NULL) = (away_goals IS NULL)))`
- `CHECK ((home_goals >= 0))`
- `FOREIGN KEY (away_club_id) REFERENCES clubs(id)`
- `FOREIGN KEY (home_club_id) REFERENCES clubs(id)`
- `FOREIGN KEY (matchday_id) REFERENCES matchdays(id)`
- `PRIMARY KEY (id)`
- `UNIQUE (matchday_id, away_club_id)`
- `UNIQUE (matchday_id, home_club_id)`

Indizes:

- `CREATE UNIQUE INDEX matches_matchday_id_away_club_id_key ON public.matches USING btree (matchday_id, away_club_id)`
- `CREATE UNIQUE INDEX matches_matchday_id_home_club_id_key ON public.matches USING btree (matchday_id, home_club_id)`
- `CREATE INDEX matches_matchday_id_idx ON public.matches USING btree (matchday_id)`
- `CREATE UNIQUE INDEX matches_pkey ON public.matches USING btree (id)`

Trigger:

- `CREATE TRIGGER no_delete BEFORE DELETE ON public.matches FOR EACH ROW EXECUTE FUNCTION forbid_delete()`
- `CREATE TRIGGER one_match_per_matchday BEFORE INSERT OR UPDATE OF matchday_id, home_club_id, away_club_id ON public.matches FOR EACH ROW EXECUTE FUNCTION guard_one_match_per_matchday()`

RLS-Policies:

- **read_matches** (SELECT, {authenticated}): `true`

### `news`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | bigint | nein |  |
| title | text | nein |  |
| body | text | nein |  |
| created_at | timestamp with time zone | nein | `now()` |
| updated_at | timestamp with time zone | ja |  |
| created_by | uuid | ja |  |
| until_kind | text | nein | `'dauerhaft'::text` |
| until_season | uuid | ja |  |
| until_number | integer | ja |  |

Bedingungen:

- `CHECK ((char_length(body) <= 4000))`
- `CHECK (((char_length(btrim(title)) >= 1) AND (char_length(btrim(title)) <= 120)))`
- `CHECK (((until_kind = ANY (ARRAY['auswertung'::text, 'spieltag'::text, 'saisonende'::text, 'dauerhaft'::text])) AND ((until_kind <> 'spieltag'::text) OR ((until_season IS NOT NULL) AND (until_number IS NOT NULL))) AND ((until_kind <> 'saisonende'::text) OR (until_season IS NOT NULL))))`
- `FOREIGN KEY (created_by) REFERENCES profiles(user_id)`
- `FOREIGN KEY (until_season) REFERENCES seasons(id)`
- `PRIMARY KEY (id)`

Indizes:

- `CREATE UNIQUE INDEX news_pkey ON public.news USING btree (id)`

RLS-Policies:

- **read_news** (SELECT, {authenticated}): `true`

### `poll_options`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | bigint | nein |  |
| poll_id | bigint | nein |  |
| pos | integer | nein |  |
| label | text | nein |  |

Bedingungen:

- `FOREIGN KEY (poll_id) REFERENCES polls(id) ON DELETE CASCADE`
- `PRIMARY KEY (id)`

Indizes:

- `CREATE UNIQUE INDEX poll_options_pkey ON public.poll_options USING btree (id)`

RLS-Policies: keine (Zugriff nur über SECURITY-DEFINER-Funktionen).

### `poll_votes`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| poll_id | bigint | nein |  |
| option_id | bigint | nein |  |
| user_id | uuid | nein |  |
| created_at | timestamp with time zone | nein | `now()` |

Bedingungen:

- `FOREIGN KEY (option_id) REFERENCES poll_options(id) ON DELETE CASCADE`
- `FOREIGN KEY (poll_id) REFERENCES polls(id) ON DELETE CASCADE`
- `PRIMARY KEY (poll_id, user_id, option_id)`

Indizes:

- `CREATE UNIQUE INDEX poll_votes_pkey ON public.poll_votes USING btree (poll_id, user_id, option_id)`

RLS-Policies: keine (Zugriff nur über SECURITY-DEFINER-Funktionen).

### `polls`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | bigint | nein |  |
| question | text | nein |  |
| multi | boolean | nein | `false` |
| vote_kind | text | nein |  |
| vote_season | uuid | ja |  |
| vote_number | integer | ja |  |
| show_kind | text | nein |  |
| show_season | uuid | ja |  |
| show_number | integer | ja |  |
| created_at | timestamp with time zone | nein | `now()` |
| created_by | uuid | ja |  |

Bedingungen:

- `CHECK ((show_kind = ANY (ARRAY['auswertung'::text, 'spieltag'::text, 'saisonende'::text, 'dauerhaft'::text])))`
- `CHECK ((vote_kind = ANY (ARRAY['auswertung'::text, 'spieltag'::text, 'saisonende'::text, 'dauerhaft'::text])))`
- `FOREIGN KEY (created_by) REFERENCES profiles(user_id)`
- `FOREIGN KEY (show_season) REFERENCES seasons(id)`
- `FOREIGN KEY (vote_season) REFERENCES seasons(id)`
- `PRIMARY KEY (id)`

Indizes:

- `CREATE UNIQUE INDEX polls_pkey ON public.polls USING btree (id)`

RLS-Policies: keine (Zugriff nur über SECURITY-DEFINER-Funktionen).

### `profiles`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| user_id | uuid | nein |  |
| display_name | text | nein |  |
| is_admin | boolean | nein | `false` |
| created_at | timestamp with time zone | nein | `now()` |

Bedingungen:

- `FOREIGN KEY (user_id) REFERENCES auth.users(id)`
- `PRIMARY KEY (user_id)`

Indizes:

- `CREATE UNIQUE INDEX profiles_pkey ON public.profiles USING btree (user_id)`

RLS-Policies:

- **read_profiles** (SELECT, {authenticated}): `((user_id = auth.uid()) OR is_admin())`

### `season_clubs`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| season_id | uuid | nein |  |
| club_id | uuid | nein |  |
| bonus_chances | integer | nein | `0` |
| miss_streak | integer | nein | `0` |
| is_inactive | boolean | nein | `false` |
| reentry_requested | boolean | nein | `false` |

Bedingungen:

- `CHECK ((bonus_chances >= 0))`
- `CHECK ((miss_streak >= 0))`
- `FOREIGN KEY (club_id) REFERENCES clubs(id)`
- `FOREIGN KEY (season_id) REFERENCES seasons(id)`
- `PRIMARY KEY (season_id, club_id)`

Indizes:

- `CREATE UNIQUE INDEX season_clubs_pkey ON public.season_clubs USING btree (season_id, club_id)`

Trigger:

- `CREATE TRIGGER freeze_participants BEFORE INSERT OR DELETE OR UPDATE ON public.season_clubs FOR EACH ROW EXECUTE FUNCTION freeze_season_clubs()`

RLS-Policies:

- **read_season_clubs** (SELECT, {authenticated}): `(is_admin() OR (club_id IN ( SELECT my_club_ids() AS my_club_ids)))`

### `season_reports`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| season_id | uuid | nein |  |
| headline | text | nein |  |
| body | text | nein |  |
| created_at | timestamp with time zone | nein | `now()` |

Bedingungen:

- `FOREIGN KEY (season_id) REFERENCES seasons(id)`
- `PRIMARY KEY (season_id)`

Indizes:

- `CREATE UNIQUE INDEX season_reports_pkey ON public.season_reports USING btree (season_id)`

RLS-Policies:

- **read_season_reports** (SELECT, {authenticated}): `true`

### `seasons`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | uuid | nein | `gen_random_uuid()` |
| name | text | nein |  |
| status | text | nein | `'planung'::text` |
| start_at | timestamp with time zone | ja |  |
| created_at | timestamp with time zone | nein | `now()` |
| max_per_week | integer | nein | `2` |
| bonus_scheme | _int4 | ja |  |
| double_round | boolean | nein | `false` |

Bedingungen:

- `CHECK (((max_per_week >= 1) AND (max_per_week <= 7)))`
- `CHECK ((status = ANY (ARRAY['planung'::text, 'laufend'::text, 'beendet'::text])))`
- `PRIMARY KEY (id)`
- `UNIQUE (name)`

Indizes:

- `CREATE UNIQUE INDEX seasons_name_key ON public.seasons USING btree (name)`
- `CREATE UNIQUE INDEX seasons_pkey ON public.seasons USING btree (id)`

Trigger:

- `CREATE TRIGGER no_delete BEFORE DELETE ON public.seasons FOR EACH ROW EXECUTE FUNCTION forbid_delete()`
- `CREATE TRIGGER season_report AFTER UPDATE OF status ON public.seasons FOR EACH ROW WHEN (((old.status IS DISTINCT FROM 'beendet'::text) AND (new.status = 'beendet'::text))) EXECUTE FUNCTION _trg_season_report()`

RLS-Policies:

- **read_seasons** (SELECT, {authenticated}): `true`

### `submissions`  (RLS: an)

| Spalte | Typ | Null | Standard |
|---|---|---|---|
| id | uuid | nein | `gen_random_uuid()` |
| match_id | uuid | nein |  |
| club_id | uuid | nein |  |
| chances | integer | nein |  |
| source | text | nein | `'manager'::text` |
| created_at | timestamp with time zone | nein | `now()` |
| updated_at | timestamp with time zone | nein | `now()` |

Bedingungen:

- `CHECK ((chances >= 0))`
- `CHECK ((source = ANY (ARRAY['manager'::text, 'auto'::text, 'admin'::text, 'ki'::text])))`
- `FOREIGN KEY (club_id) REFERENCES clubs(id)`
- `FOREIGN KEY (match_id) REFERENCES matches(id)`
- `PRIMARY KEY (id)`
- `UNIQUE (match_id, club_id)`

Indizes:

- `CREATE INDEX submissions_club_id_idx ON public.submissions USING btree (club_id)`
- `CREATE UNIQUE INDEX submissions_match_id_club_id_key ON public.submissions USING btree (match_id, club_id)`
- `CREATE UNIQUE INDEX submissions_pkey ON public.submissions USING btree (id)`

Trigger:

- `CREATE TRIGGER budget_check AFTER INSERT OR UPDATE ON public.submissions FOR EACH ROW EXECUTE FUNCTION check_budget_after()`
- `CREATE TRIGGER guard BEFORE INSERT OR DELETE OR UPDATE ON public.submissions FOR EACH ROW EXECUTE FUNCTION guard_submissions()`

RLS-Policies:

- **read_submissions** (SELECT, {authenticated}): `(is_admin() OR (club_id IN ( SELECT my_club_ids() AS my_club_ids)))`

## Views

### `v_club_managers`

```sql
SELECT c.id AS club_id,
    p.display_name
   FROM clubs c
     JOIN profiles p ON p.user_id = c.manager_id;
```

### `v_club_status`

```sql
SELECT season_id,
    club_id,
    is_inactive
   FROM season_clubs;
```

### `v_news`

```sql
SELECT id,
    title,
    body,
    created_at,
    updated_at,
    until_kind,
    until_season,
    until_number,
        CASE until_kind
            WHEN 'dauerhaft'::text THEN true
            WHEN 'auswertung'::text THEN NOT (EXISTS ( SELECT 1
               FROM matchdays d
              WHERE d.evaluated_at > n.created_at))
            WHEN 'spieltag'::text THEN NOT (EXISTS ( SELECT 1
               FROM matchdays d
              WHERE d.season_id = n.until_season AND d.number = n.until_number AND d.evaluated_at IS NOT NULL))
            WHEN 'saisonende'::text THEN COALESCE((( SELECT s.status
               FROM seasons s
              WHERE s.id = n.until_season)) <> 'beendet'::text, true)
            ELSE NULL::boolean
        END AS active
   FROM news n;
```

### `v_submission_status`

```sql
SELECT m.id AS match_id,
    c.club_id,
    (EXISTS ( SELECT 1
           FROM submissions s
          WHERE s.match_id = m.id AND s.club_id = c.club_id)) AS submitted
   FROM matches m
     CROSS JOIN LATERAL ( VALUES (m.home_club_id), (m.away_club_id)) c(club_id);
```

## Funktionen

Spalte *Aufrufbar*: `auth` = für angemeldete Nutzer per RPC freigegeben, `anon` = auch ohne Anmeldung, `–` = nur intern (Trigger, Cron oder von anderen Funktionen). *SD* = SECURITY DEFINER.

| Funktion | Rückgabe | SD | Aufrufbar |
|---|---|---|---|
| `_ai_submit(p_matchday uuid)` | void | ja | – |
| `_apply_penalty(p_season uuid, p_club uuid, p_match uuid, p_matchday uuid, p_number integer)` | integer | ja | – |
| `_apply_registration(p_club uuid, p_on boolean)` | void | ja | – |
| `_auto_register(p_club uuid)` | void | ja | – |
| `_berlin_text(p_ts timestamp with time zone)` | text |  | anon, auth |
| `_budget_available(p_season uuid, p_club uuid)` | integer | ja | – |
| `_check_club(p_name text, p_short text, p_colors text[], p_except uuid)` | void | ja | – |
| `_check_until(p_kind text, p_season uuid, p_number integer)` | void | ja | – |
| `_cleanup_news(p_matchday uuid)` | void | ja | – |
| `_club_vars(p_role text, p_club uuid)` | jsonb | ja | – |
| `_cron_evaluate(p_force boolean)` | integer | ja | – |
| `_derby_level(p_a uuid, p_b uuid)` | integer | ja | – |
| `_extra_report(p_matchday uuid, p_match uuid, p_win uuid, p_los uuid)` | jsonb | ja | – |
| `_fill(p_tpl text, p_vars jsonb)` | text |  | anon, auth |
| `_generate_reports(p_matchday uuid)` | void | ja | – |
| `_generate_season_report(p_season uuid)` | void | ja | – |
| `_h2h_ppg(p_club uuid, p_opp uuid, p_except uuid)` | numeric | ja | – |
| `_league_table_excl(p_season uuid, p_exclude uuid)` | TABLE(rank integer, club_id uuid, played integer, won integer, points integer) | ja | – |
| `_log(p_action text, p_reason text, p_old jsonb, p_new jsonb)` | void | ja | – |
| `_ordinal(n integer)` | text |  | anon, auth |
| `_planning_season()` | uuid | ja | – |
| `_registration_open()` | boolean | ja | – |
| `_report_texts()` | jsonb |  | anon, auth |
| `_report_texts_extra()` | jsonb |  | – |
| `_require_admin()` | void | ja | – |
| `_resolve_club(p_club uuid)` | uuid | ja | – |
| `_set_inactive(p_season uuid, p_club uuid, p_matchday uuid, p_number integer)` | void | ja | – |
| `_system_on()` | void | ja | – |
| `_trg_reports()` | trigger | ja | anon, auth |
| `_trg_season_report()` | trigger | ja | anon, auth |
| `_until_active(p_kind text, p_season uuid, p_number integer, p_created timestamp with time zone)` | boolean | ja | – |
| `_until_gone(p_kind text, p_season uuid, p_number integer, p_created timestamp with time zone, p_matchday uuid)` | boolean | ja | – |
| `_win_streak(p_season uuid, p_club uuid)` | integer | ja | – |
| `admin_add_club_to_season(p_season uuid, p_club uuid)` | void | ja | auth |
| `admin_assign_manager(p_club uuid, p_user uuid)` | void | ja | auth |
| `admin_confirm_reentry(p_season uuid, p_club uuid, p_reason text)` | void | ja | auth |
| `admin_correct_result(p_match uuid, p_home_chances integer, p_away_chances integer, p_reason text)` | void | ja | auth |
| `admin_create_club(p_name text, p_short text, p_colors text[])` | uuid | ja | auth |
| `admin_create_season(p_name text)` | uuid | ja | auth |
| `admin_delete_news(p_id bigint)` | void | ja | auth |
| `admin_delete_poll(p_id bigint)` | void | ja | auth |
| `admin_evaluate_matchday(p_matchday uuid)` | text | ja | auth |
| `admin_finish_season(p_season uuid)` | void | ja | auth |
| `admin_generate_schedule(p_season uuid, p_start date, p_weekdays integer[], p_time time without time zone, p_double boolean)` | integer | ja | auth |
| `admin_move_matchday(p_matchday uuid, p_new_deadline timestamp with time zone, p_reason text, p_publish boolean)` | void | ja | auth |
| `admin_remove_club_from_season(p_season uuid, p_club uuid)` | void | ja | auth |
| `admin_save_news(p_id bigint, p_title text, p_body text, p_until text, p_season uuid, p_number integer)` | bigint | ja | auth |
| `admin_save_poll(p_question text, p_options text[], p_multi boolean, p_vote_until text, p_vote_number integer, p_show_until text, p_show_number integer, p_season uuid)` | bigint | ja | auth |
| `admin_set_club_ai(p_club uuid, p_ai boolean)` | void | ja | auth |
| `admin_set_derbies(p_club uuid, p_erz uuid, p_derby uuid)` | void | ja | auth |
| `admin_set_max_per_week(p_season uuid, p_max integer)` | void | ja | auth |
| `admin_start_season(p_season uuid, p_previous_season uuid, p_bonus integer[])` | void | ja | auth |
| `admin_update_club(p_club uuid, p_name text, p_short text, p_colors text[])` | void | ja | auth |
| `champions()` | TABLE(season_id uuid, season_name text, started_at timestamp with time zone, club_id uuid, points integer, goal_diff integer, participants integer) | ja | auth |
| `check_budget_after()` | trigger | ja | – |
| `create_my_club(p_name text, p_short text, p_colors text[])` | uuid | ja | auth |
| `delete_submission(p_match uuid, p_club uuid)` | integer | ja | auth |
| `eternal_table()` | TABLE(rank integer, club_id uuid, seasons integer, played integer, won integer, drawn integer, lost integer, goals_for integer, goals_against integer, goal_diff integer, points integer, titles integer) | ja | auth |
| `forbid_delete()` | trigger |  | – |
| `forbid_update()` | trigger |  | – |
| `freeze_season_clubs()` | trigger | ja | – |
| `guard_one_match_per_matchday()` | trigger | ja | – |
| `guard_submissions()` | trigger | ja | – |
| `handle_new_user()` | trigger | ja | – |
| `is_admin()` | boolean | ja | auth |
| `league_table(p_season uuid)` | TABLE(rank integer, club_id uuid, short_name text, name text, played integer, won integer, drawn integer, lost integer, goals_for integer, goals_against integer, goal_diff integer, points integer, is_inactive boolean) | ja | auth |
| `my_budget(p_season uuid, p_club uuid)` | integer | ja | auth |
| `my_club_ids()` | SETOF uuid | ja | auth |
| `polls_feed(p_all boolean)` | jsonb | ja | auth |
| `register_club(p_club uuid, p_on boolean)` | void | ja | auth |
| `request_reentry(p_season uuid, p_club uuid)` | void | ja | auth |
| `set_club_logo(p_club uuid, p_path text)` | void | ja | auth |
| `set_club_nick(p_club uuid, p_nick text, p_genus text)` | void | ja | auth |
| `submit_chances(p_match uuid, p_chances integer, p_club uuid)` | integer | ja | auth |
| `vote_poll(p_poll bigint, p_options bigint[])` | void | ja | auth |

Den vollständigen Quelltext jeder Funktion enthalten die Migrationen in `sql/migrations/`; die zuletzt ausgeführte Datei mit `create or replace function` gewinnt.

