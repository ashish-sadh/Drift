-- 0020 — a session's sets are visible to exactly whoever can see the session.
--
-- Bug (2026-12-12): a coach opened a client's completed "Evening Workout" and
-- saw "No sets logged yet." — the server held all 13 sets.
--
-- 0012/0014 taught `live_workouts` to serve client-owned, audience-published
-- rows (trainer_id IS NULL) to coaches and friends. `live_workout_sets` kept
-- its 0001 policy, `auth.uid() in (client_id, trainer_id)`, which for a
-- broadcast session reduces to "the client only". So the session row reached
-- the viewer and its body did not.
--
-- Fix: drop the party check and let the EXISTS read the parent through ITS
-- OWN RLS. The subquery runs as the caller, so a parent row is found iff
-- `live_workouts_read_parties` lets the caller see it — audience, coach
-- history floor, friend 30-day window, all inherited, with one source of
-- truth instead of a copy that drifts again.
--
-- Policy-only; no rows read, moved or changed. Safe to run twice.

drop policy if exists live_sets_read_parties on public.live_workout_sets;
create policy live_sets_read_parties
    on public.live_workout_sets for select
    to authenticated using (
        exists (select 1 from public.live_workouts w
                where w.id = live_workout_id));
