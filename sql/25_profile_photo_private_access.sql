-- My Sadhna: private profile-photo access
-- Generated from the existing SQL 24 bucket configuration.
-- Review before applying to Supabase.

DO $preflight$
BEGIN
  IF to_regprocedure('public.my_sadhna_can_view_profile(uuid)') IS NULL THEN
    RAISE EXCEPTION
      'Required authorization function my_sadhna_can_view_profile(uuid) is missing.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets WHERE id = 'profile-photos'
  ) THEN
    RAISE EXCEPTION
      'Expected profile-photo storage bucket profile-photos does not exist.';
  END IF;
END
$preflight$;

-- Disable public access at the bucket level.
UPDATE storage.buckets
SET public = false
WHERE id = 'profile-photos';

-- Remove the old public-read policy.
DROP POLICY IF EXISTS my_sadhna_profile_photos_public_read
ON storage.objects;

-- Remove a previous version of this replacement policy, if present.
DROP POLICY IF EXISTS my_sadhna_profile_photos_authorized_read
ON storage.objects;

-- A photo is readable by its owner or an actor authorized by the
-- existing profile hierarchy. Folder names must be valid user UUIDs.
CREATE POLICY my_sadhna_profile_photos_authorized_read
ON storage.objects
FOR SELECT
TO authenticated
USING (
  bucket_id = 'profile-photos'
  AND CASE
    WHEN (storage.foldername(name))[1]
      ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    THEN
      auth.uid() = ((storage.foldername(name))[1])::uuid
      OR public.my_sadhna_can_view_profile(
        ((storage.foldername(name))[1])::uuid
      )
    ELSE false
  END
);

-- Existing INSERT / UPDATE / DELETE policies are intentionally untouched.
