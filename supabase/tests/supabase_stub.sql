-- The parts of Supabase the migration leans on, for running it on bare Postgres.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;

create schema auth;
create table auth.users (id uuid primary key default gen_random_uuid());
create function auth.uid() returns uuid language sql stable as
  $$ select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;

-- Realtime, as far as this app uses it: what was sent, and to which topic.
create schema realtime;
create table realtime.sent (id bigint generated always as identity, topic text, event text, payload jsonb, private boolean);
create function realtime.send(payload jsonb, event text, topic text, private boolean default true) returns void
  language sql as $$ insert into realtime.sent (payload, event, topic, private) values ($1, $2, $3, $4) $$;

grant usage on schema auth, public to anon, authenticated, service_role;
grant execute on function auth.uid to anon, authenticated, service_role;

-- Supabase hands out everything in public by default. The migration has to take it back.
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
