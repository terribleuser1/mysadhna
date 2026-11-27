-- My Sadhna: profile photo storage
-- Public read is intentional because profile avatars are displayed in shared
-- app surfaces (profiles/leaderboards). Upload, replacement and deletion are
-- restricted to the authenticated user's own folder.

BEGIN;

INSERT INTO storage.buckets (
  id, name, public, file_size_limit, allowed_mime_types
)
VALUES (
  'profile-photos',
  'profile-photos',
  true,
  153600,
  ARRAY['image/jpeg']::text[]
)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name,
  public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS my_sadhna_profile_photos_public_read ON storage.objects;
CREATE POLICY my_sadhna_profile_photos_public_read
ON storage.objects FOR SELECT TO public
USING (bucket_id = 'profile-photos');

DROP POLICY IF EXISTS my_sadhna_profile_photos_insert_own ON storage.objects;
CREATE POLICY my_sadhna_profile_photos_insert_own
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'profile-photos'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

DROP POLICY IF EXISTS my_sadhna_profile_photos_update_own ON storage.objects;
CREATE POLICY my_sadhna_profile_photos_update_own
ON storage.objects FOR UPDATE TO authenticated
USING (
  bucket_id = 'profile-photos'
  AND (storage.foldername(name))[1] = auth.uid()::text
)
WITH CHECK (
  bucket_id = 'profile-photos'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

DROP POLICY IF EXISTS my_sadhna_profile_photos_delete_own ON storage.objects;
CREATE POLICY my_sadhna_profile_photos_delete_own
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'profile-photos'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

COMMIT;
