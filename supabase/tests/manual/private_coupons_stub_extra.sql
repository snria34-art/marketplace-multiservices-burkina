alter table public.profiles add column if not exists phone text;
alter table public.profiles add column if not exists status text default 'ACTIVE';
alter table public.notifications add column if not exists read_at timestamptz;
alter table public.shops add column if not exists created_at timestamptz default now();
