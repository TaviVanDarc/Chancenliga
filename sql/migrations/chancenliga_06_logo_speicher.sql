-- =====================================================================
-- Chancenliga – Schritt 3b: Speicher für Vereinslogos (Supabase Storage)
-- Öffentlicher Ordner „logos", nur PNG und JPG, höchstens 1 MB.
-- Hochladen darf nur der Manager in den Ordner seines Vereins
-- (logos/<Vereins-ID>/…) oder der Administrator.
-- Kann mehrfach ausgeführt werden.
-- =====================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('logos', 'logos', true, 1048576, array['image/png', 'image/jpeg'])
on conflict (id) do update
  set public = true, file_size_limit = 1048576, allowed_mime_types = array['image/png', 'image/jpeg'];

drop policy if exists "Logos hochladen: eigener Verein oder Admin" on storage.objects;
create policy "Logos hochladen: eigener Verein oder Admin" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'logos'
    and (
      public.is_admin()
      or (storage.foldername(name))[1] in (select id::text from public.clubs where manager_id = auth.uid())
    )
  );
