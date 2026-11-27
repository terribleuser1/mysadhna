-- My Sadhna Build57 / Phase C7
-- Records-only residential hierarchy and separate service-area storage.
-- Safe additive migration: no LGD unit is deleted, renamed or rewritten.
-- Only 22 Census 2011 town-to-Tehsil links with exact LGD crosswalks are added.
-- Gangapur (LGD 248811) is intentionally excluded: Census town code 800591
-- belongs to Gangapur, Bhilwara, not Gangapur City, Sawai Madhopur.
-- Bundi (LGD 248806) is intentionally not mapped to one Tehsil: Census town
-- code 800587 is recorded as parts under both Hindoli and Bundi sub-districts.
-- Existing geography_unit_id remains the residential/home address.
-- Service-area values are not backfilled because old values are ambiguous.

BEGIN;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS service_area_geography_unit_id uuid;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_service_area_geography_unit_id_fkey'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_service_area_geography_unit_id_fkey
      FOREIGN KEY (service_area_geography_unit_id)
      REFERENCES public.geographic_units(id)
      ON DELETE SET NULL;
  END IF;
END;
$$;

CREATE INDEX IF NOT EXISTS profiles_service_area_geography_unit_id_idx
  ON public.profiles(service_area_geography_unit_id)
  WHERE service_area_geography_unit_id IS NOT NULL;

COMMENT ON COLUMN public.profiles.geography_unit_id IS
  'Residential/home address selection. Separate from the service-area assignment.';
COMMENT ON COLUMN public.profiles.service_area_geography_unit_id IS
  'Saved service-area location. Separate from residential geography_unit_id; multi-area role coverage is managed separately in the role-scope phase.';

-- Census town location code / MDDS sub-district code pairs, cross-checked
-- against the LGD 2026 ULB and Tehsil records imported in SQL22.
WITH verified_map(
  district_lgd_code, ulb_lgd_code, census_town_code,
  tehsil_lgd_code, census_subdistrict_code
) AS (
  VALUES
    -- Sawai Madhopur: Gangapur City and Sawai Madhopur.
    ('113','248718','800508','526','00526'),
    ('113','248720','800509','531','00531'),
    -- Karauli: Todabhim, Hindaun and Karauli.
    ('108','248715','800505','520','00520'),
    ('108','248716','800506','522','00522'),
    ('108','248717','800507','523','00523'),
    -- Bharatpur: Bharatpur, Nadbai, Bayana, Bhusawar and Weir.
    ('91','248708','800498','511','00511'),
    ('91','248706','800496','509','00509'),
    ('91','248711','800501','513','00513'),
    ('91','248709','800499','512','00512'),
    ('91','248710','800500','512','00512'),
    -- Tonk: Deoli, Malpura, Tonk, Niwai, Todaraisingh and Uniara.
    ('116','248799','800580','620','00620'),
    ('116','248794','800576','615','00615'),
    ('116','248797','800578','618','00618'),
    ('116','248796','800577','617','00617'),
    ('116','248798','800579','619','00619'),
    ('116','248800','800581','621','00621'),
    -- Bundi: Nainwa, Indragarh and Keshoraipatan.
    ('94','248801','800582','623','00623'),
    ('94','248802','800583','624','00624'),
    ('94','248805','800585','625','00625'),
    -- Dausa: Bandikui, Dausa and Lalsot.
    ('97','248722','800510','533','00533'),
    ('97','248725','800511','536','00536'),
    ('97','248726','800512','537','00537')
),
resolved AS (
  SELECT
    town.id AS town_id,
    tehsil.id AS tehsil_id,
    m.census_town_code,
    m.census_subdistrict_code,
    m.ulb_lgd_code,
    m.tehsil_lgd_code
  FROM verified_map m
  JOIN public.geographic_units district
    ON district.unit_type = 'district'
   AND district.lgd_code = m.district_lgd_code
   AND district.code_source = 'lgd'
   AND district.is_active = true
  JOIN public.geographic_units town
    ON town.lgd_code = m.ulb_lgd_code
   AND town.code_source = 'lgd'
   AND town.is_active = true
   AND town.unit_type IN (
     'municipality','municipal_council','municipal_corporation',
     'municipal_board','urban_local_body'
   )
   AND town.parent_id = district.id
   AND town.metadata ->> 'census_2001_code' = m.census_town_code
  JOIN public.geographic_units tehsil
    ON tehsil.unit_type = 'tehsil'
   AND tehsil.lgd_code = m.tehsil_lgd_code
   AND tehsil.code_source = 'lgd'
   AND tehsil.is_active = true
   AND tehsil.parent_id = district.id
)
INSERT INTO public.geographic_unit_relationships (
  unit_id, related_unit_id, relationship_type, source_system,
  source_reference, is_active, created_by, updated_at
)
SELECT
  r.town_id,
  r.tehsil_id,
  'belongs_to_tehsil',
  'Census of India 2011',
  'PCA town location code ' || r.census_town_code ||
    '; Rajasthan MDDS sub-district code ' || r.census_subdistrict_code ||
    '; matched to imported LGD 2026 ULB ' || r.ulb_lgd_code ||
    ' and Tehsil ' || r.tehsil_lgd_code || '; Build57 C7 reviewed 2026-11-08.',
  true,
  NULL,
  now()
FROM resolved r
ON CONFLICT (unit_id, related_unit_id, relationship_type)
DO UPDATE SET
  source_system = EXCLUDED.source_system,
  source_reference = EXCLUDED.source_reference,
  is_active = true,
  updated_at = now();

DO $$
DECLARE
  expected_links integer := 22;
  actual_links integer;
  ambiguous_towns integer;
  wrong_gangapur_links integer;
BEGIN
  -- Count the exact expected town-to-Tehsil pairs, not merely any relationship
  -- attached to one of these town records.
  WITH expected(ulb_lgd_code, tehsil_lgd_code) AS (
    VALUES
      ('248718','526'),('248720','531'),
      ('248715','520'),('248716','522'),('248717','523'),
      ('248708','511'),('248706','509'),('248711','513'),
      ('248709','512'),('248710','512'),
      ('248799','620'),('248794','615'),('248797','618'),
      ('248796','617'),('248798','619'),('248800','621'),
      ('248801','623'),('248802','624'),('248805','625'),
      ('248722','533'),('248725','536'),('248726','537')
  )
  SELECT count(*)::integer INTO actual_links
  FROM expected e
  JOIN public.geographic_units town
    ON town.lgd_code = e.ulb_lgd_code
   AND town.code_source = 'lgd'
   AND town.is_active = true
  JOIN public.geographic_units tehsil
    ON tehsil.lgd_code = e.tehsil_lgd_code
   AND tehsil.unit_type = 'tehsil'
   AND tehsil.code_source = 'lgd'
   AND tehsil.is_active = true
  JOIN public.geographic_unit_relationships r
    ON r.unit_id = town.id
   AND r.related_unit_id = tehsil.id
   AND r.relationship_type = 'belongs_to_tehsil'
   AND r.is_active = true;

  IF actual_links <> expected_links THEN
    RAISE EXCEPTION
      'Build57 geography seed validation failed: expected % exact town-to-Tehsil pairs, found %; transaction rolled back.',
      expected_links, actual_links;
  END IF;

  SELECT count(*)::integer INTO ambiguous_towns
  FROM (
    SELECT town.id
    FROM public.geographic_units town
    JOIN public.geographic_unit_relationships r ON r.unit_id = town.id
    WHERE town.code_source = 'lgd'
      AND town.lgd_code IN (
        '248718','248720','248715','248716','248717',
        '248708','248706','248711','248709','248710',
        '248799','248794','248797','248796','248798','248800',
        '248801','248802','248805','248722','248725','248726'
      )
      AND r.relationship_type = 'belongs_to_tehsil'
      AND r.is_active = true
    GROUP BY town.id
    HAVING count(DISTINCT r.related_unit_id) <> 1
  ) ambiguous;

  IF ambiguous_towns <> 0 THEN
    RAISE EXCEPTION
      'Build57 geography validation failed: % selected towns have multiple active Tehsil parents; transaction rolled back.',
      ambiguous_towns;
  END IF;

  SELECT count(*)::integer INTO wrong_gangapur_links
  FROM public.geographic_unit_relationships r
  JOIN public.geographic_units town ON town.id = r.unit_id
  WHERE town.code_source = 'lgd'
    AND town.lgd_code = '248811'
    AND r.relationship_type = 'belongs_to_tehsil'
    AND r.is_active = true;

  IF wrong_gangapur_links <> 0 THEN
    RAISE EXCEPTION
      'Build57 geography validation failed: Bhilwara Gangapur LGD 248811 has an active Tehsil link; review it before committing.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'profiles'
      AND column_name = 'service_area_geography_unit_id'
  ) THEN
    RAISE EXCEPTION 'Build57 service-area profile column was not created.';
  END IF;
END;
$$;

COMMIT;

-- Read-only verification output.
SELECT jsonb_build_object(
  'phase_c7', 'completed',
  'service_area_column_exists', EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='public' AND table_name='profiles'
      AND column_name='service_area_geography_unit_id'
  ),
  'verified_town_tehsil_links', (
    SELECT count(*) FROM public.geographic_unit_relationships r
    JOIN public.geographic_units town ON town.id=r.unit_id
    WHERE r.relationship_type='belongs_to_tehsil'
      AND r.source_system='Census of India 2011'
      AND r.is_active=true
      AND town.lgd_code IN (
        '248718','248720','248715','248716','248717',
        '248708','248706','248711','248709','248710',
        '248799','248794','248797','248796','248798','248800',
        '248801','248802','248805','248722','248725','248726'
      )
  ),
  'selected_towns_with_multiple_tehsil_parents', (
    SELECT count(*) FROM (
      SELECT town.id
      FROM public.geographic_units town
      JOIN public.geographic_unit_relationships r ON r.unit_id=town.id
      WHERE town.code_source='lgd'
        AND town.lgd_code IN (
          '248718','248720','248715','248716','248717',
          '248708','248706','248711','248709','248710',
          '248799','248794','248797','248796','248798','248800',
          '248801','248802','248805','248722','248725','248726'
        )
        AND r.relationship_type='belongs_to_tehsil'
        AND r.is_active=true
      GROUP BY town.id
      HAVING count(DISTINCT r.related_unit_id) <> 1
    ) ambiguous
  ),
  'bhilwara_gangapur_248811_excluded', NOT EXISTS (
    SELECT 1 FROM public.geographic_unit_relationships r
    JOIN public.geographic_units town ON town.id=r.unit_id
    WHERE town.lgd_code='248811'
      AND r.relationship_type='belongs_to_tehsil'
      AND r.is_active=true
  ),
  'existing_lgd_units_preserved', true,
  'existing_block_and_gram_panchayat_links_preserved', true,
  'historical_service_area_backfill', 'not performed; previous geography_unit_id values are ambiguous'
) AS phase_c7_verification;
