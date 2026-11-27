-- MY SADHNA — PHASE B1
-- Shared option catalogues + personal book/seva selections + itemized daily durations.
-- Custom values typed after choosing "Other" become immediately available to everyone
-- in that field. Super Admin can rename, deactivate, restore, or add values at any time.
-- Historical entries retain label_snapshot even when a catalogue value is retired.
-- Run as ONE complete query after successful SQL 14.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.devotees') IS NULL
     OR to_regclass('public.sadhana_entries') IS NULL
     OR to_regclass('public.devotee_role_assignments') IS NULL
     OR to_regclass('public.app_permissions') IS NULL
     OR to_regprocedure('public.my_sadhna_current_devotee_id()') IS NULL
     OR to_regprocedure('public.my_sadhna_can_record_sadhana(uuid)') IS NULL
     OR to_regprocedure('public.my_sadhna_has_permission(text)') IS NULL
     OR to_regprocedure('public.my_sadhna_can_manage_donations()') IS NULL
     OR to_regprocedure('public.my_sadhna_is_super_admin()') IS NULL THEN
    RAISE EXCEPTION 'Phase B preflight failed. Run the corrected SQL 14 foundation first.';
  END IF;
END;
$preflight$;

-- 1. Generic global option catalog. This supports every controlled field with an Other option.
CREATE TABLE IF NOT EXISTS public.option_sets (
  option_set_key text PRIMARY KEY,
  display_name text NOT NULL,
  description text,
  allow_user_additions boolean NOT NULL DEFAULT true,
  required_permission_code text NULL,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.option_values (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  option_set_key text NOT NULL REFERENCES public.option_sets(option_set_key) ON DELETE RESTRICT,
  scope_key text NOT NULL DEFAULT '',
  label text NOT NULL CHECK (length(btrim(label)) BETWEEN 1 AND 140),
  normalized_label text GENERATED ALWAYS AS
    (lower(regexp_replace(btrim(label), '\s+', ' ', 'g'))) STORED,
  source text NOT NULL DEFAULT 'user_other' CHECK (source IN ('system', 'user_other', 'admin')),
  is_active boolean NOT NULL DEFAULT true,
  is_system boolean NOT NULL DEFAULT false,
  created_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.option_sets
  ADD COLUMN IF NOT EXISTS required_permission_code text NULL;
ALTER TABLE public.option_values ADD COLUMN IF NOT EXISTS scope_key text NOT NULL DEFAULT '';
DROP INDEX IF EXISTS public.option_values_set_normalized_uq;
CREATE UNIQUE INDEX IF NOT EXISTS option_values_set_scope_normalized_uq
  ON public.option_values(option_set_key, scope_key, normalized_label);
CREATE INDEX IF NOT EXISTS option_values_active_label_idx
  ON public.option_values(option_set_key, scope_key, lower(label)) WHERE is_active = true;

INSERT INTO public.option_sets(option_set_key, display_name, description, allow_user_additions)
VALUES
  ('book', 'BBT / Spiritual Books', 'Books selected in daily Sadhana reading.', true),
  ('seva', 'Seva', 'Devotional services selected in daily Sadhana.', true),
  ('profession', 'Profession', 'Profession choices in devotee profiles.', true),
  ('education', 'Education', 'Education choices in devotee profiles.', true),
  ('city', 'City / Town (by State)', 'Legacy profile city choices, scoped to the selected state until official geography is imported.', true),
  ('hearing_type', 'Hearing Type', 'Types of spiritual hearing and classes.', true),
  ('donation_purpose', 'Donation Purpose', 'Donation purposes available to the private donation manager.', true),
  ('calendar_event_category', 'Calendar Event Category', 'Categories for local calendar events.', true),
  ('followup_category', 'Follow-up Category', 'Categories for counselling follow-ups.', true)
ON CONFLICT(option_set_key) DO UPDATE SET
  display_name = EXCLUDED.display_name,
  description = EXCLUDED.description,
  updated_at = now();

-- Staff-only categories may be extended only by roles with the relevant permission.
UPDATE public.option_sets
SET required_permission_code = CASE option_set_key
  WHEN 'calendar_event_category' THEN 'calendar.events.create'
  WHEN 'followup_category' THEN 'followups.manage'
  ELSE required_permission_code
END
WHERE option_set_key IN ('calendar_event_category','followup_category');

-- Core BBT titles. Catalogue is editable by Super Admin; translations/editions can be added later.
INSERT INTO public.option_values(option_set_key, label, source, is_system, is_active)
VALUES
 ('book','Bhagavad-gita As It Is','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 1','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 2','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 3','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 4','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 5','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 6','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 7','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 8','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 9','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 10','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 11','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Canto 12','system',true,true),
 ('book','Śrī Caitanya-caritāmṛta','system',true,true),
 ('book','The Nectar of Devotion','system',true,true),
 ('book','The Nectar of Instruction','system',true,true),
 ('book','Śrī Īśopaniṣad','system',true,true),
 ('book','Teachings of Lord Caitanya','system',true,true),
 ('book','Kṛṣṇa Book','system',true,true),
 ('book','Science of Self-Realization','system',true,true),
 ('book','Journey of Self-Discovery','system',true,true),
 ('book','Perfect Questions, Perfect Answers','system',true,true),
 ('book','Beyond Birth and Death','system',true,true),
 ('book','Raja-Vidya: The King of Knowledge','system',true,true),
 ('book','Easy Journey to Other Planets','system',true,true),
 ('book','The Perfection of Yoga','system',true,true),
 ('book','The Path of Perfection','system',true,true),
 ('book','Life Comes From Life','system',true,true),
 ('book','On the Way to Kṛṣṇa','system',true,true),
 ('book','The Laws of Nature','system',true,true),
 ('book','A Second Chance','system',true,true),
 ('book','Acharya','system',true,true),
 ('book','Beyond Illusion and Doubt','system',true,true),
 ('book','Chant and Be Happy','system',true,true),
 ('book','Civilization and Transcendence','system',true,true),
 ('book','Śrī Brahma-saṁhitā','system',true,true),
 ('book','Śrī Bṛhad-bhāgavatāmṛta — Volume 1','system',true,true),
 ('book','Śrī Bṛhad-bhāgavatāmṛta — Volume 2','system',true,true),
 ('book','Śrī Bṛhad-bhāgavatāmṛta — Volume 3','system',true,true),
 ('book','Śrīla Prabhupāda-līlāmṛta','system',true,true),
 ('book','Śrīmad Bhagavad-gītā Verse Book','system',true,true),
 ('book','Teachings of Lord Kapila','system',true,true),
 ('book','Teachings of Queen Kuntī','system',true,true),
 ('book','Temple Bhajan Book','system',true,true),
 ('book','The Art of Transcendence','system',true,true),
 ('book','The Book of Eggfree Cakes','system',true,true),
 ('book','The Hare Krishna Book of Vegetarian Cooking','system',true,true),
 ('book','The Hare Krishna Music Book','system',true,true),
 ('book','The Hidden Glory of India','system',true,true),
 ('book','The Higher Taste','system',true,true),
 ('book','The Path of Yoga','system',true,true),
 ('book','The Quest for Enlightenment','system',true,true),
 ('book','Veda, Secrets from the East: An Anthology','system',true,true),
 ('book','Vedic Cosmography and Astronomy','system',true,true),
 ('book','Vegetarian World Food','system',true,true),
 ('book','Your Ever Well-Wisher','system',true,true),
 ('book','Śrīmad-Bhāgavatam — Complete Set','system',true,true),
 ('seva','Deity Worship Assistance','system',true,true),
 ('seva','Flower Garland Making','system',true,true),
 ('seva','Flower Decoration','system',true,true),
 ('seva','Temple Cleaning','system',true,true),
 ('seva','Temple Maintenance','system',true,true),
 ('seva','Cooking for the Deities / Devotees','system',true,true),
 ('seva','Kitchen Preparation','system',true,true),
 ('seva','Prasadam Distribution','system',true,true),
 ('seva','Kitchen Cleaning','system',true,true),
 ('seva','Book Distribution','system',true,true),
 ('seva','Harinam Sankirtan','system',true,true),
 ('seva','Kirtan / Bhajan','system',true,true),
 ('seva','Village Preaching','system',true,true),
 ('seva','Home Program / Bhagavad-gita Class','system',true,true),
 ('seva','Guest Reception','system',true,true),
 ('seva','Festival Management','system',true,true),
 ('seva','Festival Decoration','system',true,true),
 ('seva','Event Coordination','system',true,true),
 ('seva','Poster / Graphic Design','system',true,true),
 ('seva','Video Editing','system',true,true),
 ('seva','Photography','system',true,true),
 ('seva','Social Media / Publicity','system',true,true),
 ('seva','Website / Computer Assistance','system',true,true),
 ('seva','Fundraising Assistance','system',true,true),
 ('seva','Book Table Management','system',true,true),
 ('seva','Transportation / Logistics','system',true,true),
 ('seva','Gardening / Cow Care','system',true,true),
 ('seva','Cleaning and Sanitation','system',true,true),
 ('seva','Administration / Data Entry','system',true,true),
 ('seva','Counselling / Devotee Care','system',true,true),
 ('seva','Food Relief / Annadaan','system',true,true),
 ('profession','Job / Service','system',true,true),
 ('profession','Business','system',true,true),
 ('profession','Housewife / Homemaker','system',true,true),
 ('profession','Retired','system',true,true),
 ('profession','Teacher','system',true,true),
 ('profession','Student','system',true,true),
 ('profession','Farmer','system',true,true),
 ('profession','Self-employed / Freelancer','system',true,true),
 ('profession','Religious / Temple Service','system',true,true),
 ('profession','Not currently working','system',true,true),
 ('education','Below 10th','system',true,true),
 ('education','10th Pass','system',true,true),
 ('education','12th Pass','system',true,true),
 ('education','Diploma','system',true,true),
 ('education','Currently pursuing Graduation','system',true,true),
 ('education','Graduate','system',true,true),
 ('education','Postgraduate','system',true,true),
 ('education','PhD / Doctorate','system',true,true),
 ('hearing_type','Śrīmad-Bhāgavatam Class','system',true,true),
 ('hearing_type','Bhagavad-gītā Class','system',true,true),
 ('hearing_type','Śrī Caitanya-caritāmṛta Class','system',true,true),
 ('hearing_type','Kirtan / Hari-katha','system',true,true),
 ('hearing_type','Online Lecture','system',true,true),
 ('hearing_type','Temple Program','system',true,true),
 ('donation_purpose','Nitya Seva','system',true,true),
 ('donation_purpose','General','system',true,true),
 ('donation_purpose','Annadaan','system',true,true),
 ('donation_purpose','Life Membership','system',true,true),
 ('donation_purpose','Festival','system',true,true),
 ('donation_purpose','Other','system',true,true),
 ('calendar_event_category','Ekadashi','system',true,true),
 ('calendar_event_category','Festival','system',true,true),
 ('calendar_event_category','Temple Program','system',true,true),
 ('calendar_event_category','Sankirtan / Outreach','system',true,true),
 ('calendar_event_category','Other Local Event','system',true,true),
 ('followup_category','Phone Call','system',true,true),
 ('followup_category','Home Visit','system',true,true),
 ('followup_category','Sadhana Support','system',true,true),
 ('followup_category','Reading Follow-up','system',true,true),
 ('followup_category','Festival Invitation','system',true,true)
ON CONFLICT(option_set_key, scope_key, normalized_label) DO NOTHING;

-- Existing profile picker compatibility values, scoped to the state field.
-- This is NOT the official LGD geography import; Phase D replaces legacy location values with official units.
INSERT INTO public.option_values(option_set_key,scope_key,label,source,is_active,is_system)
VALUES
  ('city','Andhra Pradesh','Amaravati','system',true,true),
  ('city','Andhra Pradesh','Visakhapatnam','system',true,true),
  ('city','Andhra Pradesh','Vijayawada','system',true,true),
  ('city','Andhra Pradesh','Guntur','system',true,true),
  ('city','Andhra Pradesh','Tirupati','system',true,true),
  ('city','Andhra Pradesh','Nellore','system',true,true),
  ('city','Andhra Pradesh','Kurnool','system',true,true),
  ('city','Arunachal Pradesh','Itanagar','system',true,true),
  ('city','Arunachal Pradesh','Naharlagun','system',true,true),
  ('city','Arunachal Pradesh','Tawang','system',true,true),
  ('city','Arunachal Pradesh','Pasighat','system',true,true),
  ('city','Assam','Guwahati','system',true,true),
  ('city','Assam','Silchar','system',true,true),
  ('city','Assam','Dibrugarh','system',true,true),
  ('city','Assam','Jorhat','system',true,true),
  ('city','Assam','Tezpur','system',true,true),
  ('city','Bihar','Patna','system',true,true),
  ('city','Bihar','Gaya','system',true,true),
  ('city','Bihar','Bhagalpur','system',true,true),
  ('city','Bihar','Muzaffarpur','system',true,true),
  ('city','Bihar','Darbhanga','system',true,true),
  ('city','Chhattisgarh','Raipur','system',true,true),
  ('city','Chhattisgarh','Bhilai','system',true,true),
  ('city','Chhattisgarh','Bilaspur','system',true,true),
  ('city','Chhattisgarh','Korba','system',true,true),
  ('city','Chhattisgarh','Durg','system',true,true),
  ('city','Goa','Panaji','system',true,true),
  ('city','Goa','Margao','system',true,true),
  ('city','Goa','Vasco da Gama','system',true,true),
  ('city','Goa','Mapusa','system',true,true),
  ('city','Gujarat','Ahmedabad','system',true,true),
  ('city','Gujarat','Surat','system',true,true),
  ('city','Gujarat','Vadodara','system',true,true),
  ('city','Gujarat','Rajkot','system',true,true),
  ('city','Gujarat','Bhavnagar','system',true,true),
  ('city','Gujarat','Jamnagar','system',true,true),
  ('city','Gujarat','Gandhinagar','system',true,true),
  ('city','Gujarat','Dwarka','system',true,true),
  ('city','Haryana','Chandigarh','system',true,true),
  ('city','Haryana','Gurugram','system',true,true),
  ('city','Haryana','Faridabad','system',true,true),
  ('city','Haryana','Panipat','system',true,true),
  ('city','Haryana','Ambala','system',true,true),
  ('city','Haryana','Karnal','system',true,true),
  ('city','Haryana','Hisar','system',true,true),
  ('city','Haryana','Kurukshetra','system',true,true),
  ('city','Himachal Pradesh','Shimla','system',true,true),
  ('city','Himachal Pradesh','Dharamshala','system',true,true),
  ('city','Himachal Pradesh','Mandi','system',true,true),
  ('city','Himachal Pradesh','Solan','system',true,true),
  ('city','Himachal Pradesh','Kullu','system',true,true),
  ('city','Jharkhand','Ranchi','system',true,true),
  ('city','Jharkhand','Jamshedpur','system',true,true),
  ('city','Jharkhand','Dhanbad','system',true,true),
  ('city','Jharkhand','Bokaro','system',true,true),
  ('city','Jharkhand','Deoghar','system',true,true),
  ('city','Karnataka','Bengaluru','system',true,true),
  ('city','Karnataka','Mysuru','system',true,true),
  ('city','Karnataka','Mangaluru','system',true,true),
  ('city','Karnataka','Hubballi','system',true,true),
  ('city','Karnataka','Belagavi','system',true,true),
  ('city','Karnataka','Udupi','system',true,true),
  ('city','Kerala','Thiruvananthapuram','system',true,true),
  ('city','Kerala','Kochi','system',true,true),
  ('city','Kerala','Kozhikode','system',true,true),
  ('city','Kerala','Thrissur','system',true,true),
  ('city','Kerala','Kollam','system',true,true),
  ('city','Madhya Pradesh','Bhopal','system',true,true),
  ('city','Madhya Pradesh','Indore','system',true,true),
  ('city','Madhya Pradesh','Gwalior','system',true,true),
  ('city','Madhya Pradesh','Jabalpur','system',true,true),
  ('city','Madhya Pradesh','Ujjain','system',true,true),
  ('city','Madhya Pradesh','Sagar','system',true,true),
  ('city','Maharashtra','Mumbai','system',true,true),
  ('city','Maharashtra','Pune','system',true,true),
  ('city','Maharashtra','Nagpur','system',true,true),
  ('city','Maharashtra','Nashik','system',true,true),
  ('city','Maharashtra','Thane','system',true,true),
  ('city','Maharashtra','Aurangabad','system',true,true),
  ('city','Maharashtra','Solapur','system',true,true),
  ('city','Maharashtra','Kolhapur','system',true,true),
  ('city','Maharashtra','Navi Mumbai','system',true,true),
  ('city','Manipur','Imphal','system',true,true),
  ('city','Manipur','Thoubal','system',true,true),
  ('city','Manipur','Churachandpur','system',true,true),
  ('city','Meghalaya','Shillong','system',true,true),
  ('city','Meghalaya','Tura','system',true,true),
  ('city','Meghalaya','Jowai','system',true,true),
  ('city','Mizoram','Aizawl','system',true,true),
  ('city','Mizoram','Lunglei','system',true,true),
  ('city','Mizoram','Champhai','system',true,true),
  ('city','Nagaland','Kohima','system',true,true),
  ('city','Nagaland','Dimapur','system',true,true),
  ('city','Nagaland','Mokokchung','system',true,true),
  ('city','Odisha','Bhubaneswar','system',true,true),
  ('city','Odisha','Puri','system',true,true),
  ('city','Odisha','Cuttack','system',true,true),
  ('city','Odisha','Rourkela','system',true,true),
  ('city','Odisha','Sambalpur','system',true,true),
  ('city','Punjab','Amritsar','system',true,true),
  ('city','Punjab','Ludhiana','system',true,true),
  ('city','Punjab','Jalandhar','system',true,true),
  ('city','Punjab','Patiala','system',true,true),
  ('city','Punjab','Bathinda','system',true,true),
  ('city','Punjab','Mohali','system',true,true),
  ('city','Rajasthan','Jaipur','system',true,true),
  ('city','Rajasthan','Sawai Madhopur','system',true,true),
  ('city','Rajasthan','Kota','system',true,true),
  ('city','Rajasthan','Jodhpur','system',true,true),
  ('city','Rajasthan','Udaipur','system',true,true),
  ('city','Rajasthan','Ajmer','system',true,true),
  ('city','Rajasthan','Bikaner','system',true,true),
  ('city','Rajasthan','Alwar','system',true,true),
  ('city','Rajasthan','Bhilwara','system',true,true),
  ('city','Rajasthan','Sikar','system',true,true),
  ('city','Rajasthan','Bharatpur','system',true,true),
  ('city','Sikkim','Gangtok','system',true,true),
  ('city','Sikkim','Namchi','system',true,true),
  ('city','Sikkim','Gyalshing','system',true,true),
  ('city','Tamil Nadu','Chennai','system',true,true),
  ('city','Tamil Nadu','Coimbatore','system',true,true),
  ('city','Tamil Nadu','Madurai','system',true,true),
  ('city','Tamil Nadu','Tiruchirappalli','system',true,true),
  ('city','Tamil Nadu','Salem','system',true,true),
  ('city','Tamil Nadu','Tirunelveli','system',true,true),
  ('city','Telangana','Hyderabad','system',true,true),
  ('city','Telangana','Warangal','system',true,true),
  ('city','Telangana','Nizamabad','system',true,true),
  ('city','Telangana','Karimnagar','system',true,true),
  ('city','Telangana','Khammam','system',true,true),
  ('city','Tripura','Agartala','system',true,true),
  ('city','Tripura','Udaipur','system',true,true),
  ('city','Tripura','Dharmanagar','system',true,true),
  ('city','Uttar Pradesh','Lucknow','system',true,true),
  ('city','Uttar Pradesh','Vrindavan','system',true,true),
  ('city','Uttar Pradesh','Mathura','system',true,true),
  ('city','Uttar Pradesh','Varanasi','system',true,true),
  ('city','Uttar Pradesh','Kanpur','system',true,true),
  ('city','Uttar Pradesh','Agra','system',true,true),
  ('city','Uttar Pradesh','Prayagraj','system',true,true),
  ('city','Uttar Pradesh','Ayodhya','system',true,true),
  ('city','Uttar Pradesh','Noida','system',true,true),
  ('city','Uttar Pradesh','Ghaziabad','system',true,true),
  ('city','Uttar Pradesh','Meerut','system',true,true),
  ('city','Uttar Pradesh','Bareilly','system',true,true),
  ('city','Uttarakhand','Dehradun','system',true,true),
  ('city','Uttarakhand','Haridwar','system',true,true),
  ('city','Uttarakhand','Rishikesh','system',true,true),
  ('city','Uttarakhand','Haldwani','system',true,true),
  ('city','Uttarakhand','Roorkee','system',true,true),
  ('city','West Bengal','Kolkata','system',true,true),
  ('city','West Bengal','Mayapur','system',true,true),
  ('city','West Bengal','Howrah','system',true,true),
  ('city','West Bengal','Siliguri','system',true,true),
  ('city','West Bengal','Durgapur','system',true,true),
  ('city','West Bengal','Asansol','system',true,true),
  ('city','West Bengal','Kharagpur','system',true,true),
  ('city','Andaman & Nicobar Islands','Port Blair','system',true,true),
  ('city','Chandigarh','Chandigarh','system',true,true),
  ('city','Dadra & Nagar Haveli and Daman & Diu','Daman','system',true,true),
  ('city','Dadra & Nagar Haveli and Daman & Diu','Silvassa','system',true,true),
  ('city','Dadra & Nagar Haveli and Daman & Diu','Diu','system',true,true),
  ('city','Delhi (NCT)','New Delhi','system',true,true),
  ('city','Delhi (NCT)','North Delhi','system',true,true),
  ('city','Delhi (NCT)','South Delhi','system',true,true),
  ('city','Delhi (NCT)','East Delhi','system',true,true),
  ('city','Delhi (NCT)','West Delhi','system',true,true),
  ('city','Jammu & Kashmir','Jammu','system',true,true),
  ('city','Jammu & Kashmir','Srinagar','system',true,true),
  ('city','Jammu & Kashmir','Udhampur','system',true,true),
  ('city','Jammu & Kashmir','Anantnag','system',true,true),
  ('city','Ladakh','Leh','system',true,true),
  ('city','Ladakh','Kargil','system',true,true),
  ('city','Lakshadweep','Kavaratti','system',true,true),
  ('city','Puducherry','Puducherry','system',true,true),
  ('city','Puducherry','Karaikal','system',true,true),
  ('city','Puducherry','Mahe','system',true,true),
  ('city','Puducherry','Yanam','system',true,true),
  ('city','Delhi NCR','New Delhi','system',true,true),
  ('city','Delhi NCR','North Delhi','system',true,true),
  ('city','Delhi NCR','South Delhi','system',true,true),
  ('city','Delhi NCR','East Delhi','system',true,true),
  ('city','Delhi NCR','West Delhi','system',true,true),
  ('city','Delhi NCR','Noida','system',true,true),
  ('city','Delhi NCR','Gurugram','system',true,true),
  ('city','Delhi NCR','Faridabad','system',true,true),
  ('city','Delhi NCR','Ghaziabad','system',true,true)
ON CONFLICT(option_set_key,scope_key,normalized_label) DO NOTHING;

-- Bring forward values already used in profiles so current devotees do not lose
-- their selectable profession, education, or state-scoped city choices.
INSERT INTO public.option_values(option_set_key,scope_key,label,source,is_active,created_by_user_id)
SELECT 'profession','',btrim(p.profession),'user_other',true,p.id
FROM public.profiles p
WHERE p.profession IS NOT NULL
  AND length(btrim(p.profession)) BETWEEN 1 AND 140
  AND lower(btrim(p.profession)) <> 'other'
ON CONFLICT(option_set_key,scope_key,normalized_label) DO NOTHING;

INSERT INTO public.option_values(option_set_key,scope_key,label,source,is_active,created_by_user_id)
SELECT 'education','',btrim(p.education),'user_other',true,p.id
FROM public.profiles p
WHERE p.education IS NOT NULL
  AND length(btrim(p.education)) BETWEEN 1 AND 140
  AND lower(btrim(p.education)) <> 'other'
ON CONFLICT(option_set_key,scope_key,normalized_label) DO NOTHING;

INSERT INTO public.option_values(option_set_key,scope_key,label,source,is_active,created_by_user_id)
SELECT 'city',btrim(p.state),btrim(p.city),'user_other',true,p.id
FROM public.profiles p
WHERE p.city IS NOT NULL AND p.state IS NOT NULL
  AND length(btrim(p.city)) BETWEEN 1 AND 140
  AND lower(btrim(p.city)) <> 'other'
ON CONFLICT(option_set_key,scope_key,normalized_label) DO NOTHING;

-- 2. Permission-controlled visibility and admin management.
ALTER TABLE public.option_sets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.option_values ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_option_sets_read ON public.option_sets;
DROP POLICY IF EXISTS my_sadhna_option_sets_admin_manage ON public.option_sets;
DROP POLICY IF EXISTS my_sadhna_option_values_read ON public.option_values;
DROP POLICY IF EXISTS my_sadhna_option_values_admin_manage ON public.option_values;
CREATE POLICY my_sadhna_option_sets_read ON public.option_sets
  FOR SELECT TO authenticated USING (
    (option_set_key NOT IN ('donation_purpose','followup_category','calendar_event_category')
      AND (is_active OR public.my_sadhna_is_super_admin()))
    OR (option_set_key = 'donation_purpose' AND public.my_sadhna_can_manage_donations())
    OR (option_set_key = 'followup_category' AND public.my_sadhna_has_permission('followups.view'))
    OR (option_set_key = 'calendar_event_category' AND public.my_sadhna_has_permission('calendar.events.create'))
  );
CREATE POLICY my_sadhna_option_sets_admin_manage ON public.option_sets
  FOR ALL TO authenticated USING (public.my_sadhna_is_super_admin())
  WITH CHECK (public.my_sadhna_is_super_admin());
CREATE POLICY my_sadhna_option_values_read ON public.option_values
  FOR SELECT TO authenticated USING (
    (option_set_key NOT IN ('donation_purpose','followup_category','calendar_event_category')
      AND (is_active OR public.my_sadhna_is_super_admin()))
    OR (option_set_key = 'donation_purpose' AND public.my_sadhna_can_manage_donations())
    OR (option_set_key = 'followup_category' AND public.my_sadhna_has_permission('followups.view'))
    OR (option_set_key = 'calendar_event_category' AND public.my_sadhna_has_permission('calendar.events.create'))
  );
CREATE POLICY my_sadhna_option_values_admin_manage ON public.option_values
  FOR ALL TO authenticated USING (public.my_sadhna_is_super_admin())
  WITH CHECK (public.my_sadhna_is_super_admin());
REVOKE ALL ON public.option_sets, public.option_values FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.option_sets, public.option_values TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.option_sets, public.option_values TO authenticated;

-- Any authenticated user may submit a typed Other value. The normalized unique key
-- prevents duplicate spellings; successful submissions are immediately global.
DROP FUNCTION IF EXISTS public.my_sadhna_add_catalog_option(text,text);
CREATE OR REPLACE FUNCTION public.my_sadhna_add_catalog_option(
  p_option_set_key text,
  p_label text,
  p_scope_key text DEFAULT ''
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_id uuid;
  v_allow boolean;
  v_required_permission text;
  v_scope text := coalesce(nullif(btrim(p_scope_key),''),'');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in is required to add an option.' USING ERRCODE = '42501';
  END IF;
  IF p_label IS NULL OR length(btrim(p_label)) < 2 OR length(btrim(p_label)) > 140 THEN
    RAISE EXCEPTION 'Enter an option between 2 and 140 characters.' USING ERRCODE = '22023';
  END IF;
  IF p_option_set_key = 'donation_purpose' AND NOT public.my_sadhna_can_manage_donations() THEN
    RAISE EXCEPTION 'Donation purposes are private to the designated Donation Manager and Super Admin.' USING ERRCODE = '42501';
  END IF;
  IF p_option_set_key = 'city' AND v_scope = '' THEN
    RAISE EXCEPTION 'A city option must be linked to its parent state.' USING ERRCODE = '22023';
  END IF;
  SELECT allow_user_additions, required_permission_code
    INTO v_allow, v_required_permission
  FROM public.option_sets
  WHERE option_set_key = p_option_set_key AND is_active = true;
  IF NOT FOUND OR NOT coalesce(v_allow, false) THEN
    RAISE EXCEPTION 'This field does not accept new user options.' USING ERRCODE = '42501';
  END IF;
  IF v_required_permission IS NOT NULL
     AND NOT public.my_sadhna_has_permission(v_required_permission) THEN
    RAISE EXCEPTION 'Your role does not have permission to add options to this field.' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.option_values(option_set_key, scope_key, label, source, is_active, created_by_user_id)
  VALUES (p_option_set_key, v_scope, btrim(regexp_replace(p_label, '\s+', ' ', 'g')), 'user_other', true, auth.uid())
  ON CONFLICT(option_set_key, scope_key, normalized_label) DO NOTHING;
  SELECT id INTO v_id
  FROM public.option_values
  WHERE option_set_key = p_option_set_key
    AND scope_key = v_scope
    AND normalized_label = lower(regexp_replace(btrim(p_label), '\s+', ' ', 'g'))
    AND is_active = true;
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'This option was previously removed by the Super Admin. Please choose another value or ask the administrator to restore it.';
  END IF;
  RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_add_catalog_option(text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_add_catalog_option(text,text,text) TO authenticated;

-- Super Admin can edit labels and retire/restore values; history uses snapshots.
CREATE OR REPLACE FUNCTION public.my_sadhna_admin_set_catalog_option(
  p_option_value_id uuid,
  p_label text,
  p_is_active boolean
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_old_label text;
  v_scope_key text;
  v_option_set_key text;
BEGIN
  IF NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'Only Super Admin can manage global options.' USING ERRCODE = '42501';
  END IF;
  IF p_label IS NULL OR length(btrim(p_label)) < 1 OR length(btrim(p_label)) > 140 THEN
    RAISE EXCEPTION 'Option name must be between 1 and 140 characters.' USING ERRCODE = '22023';
  END IF;
  SELECT label, scope_key, option_set_key
    INTO v_old_label, v_scope_key, v_option_set_key
  FROM public.option_values
  WHERE id = p_option_value_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Option not found.'; END IF;
  UPDATE public.option_values
  SET label = btrim(regexp_replace(p_label, '\s+', ' ', 'g')),
      is_active = p_is_active,
      updated_by_user_id = auth.uid(),
      updated_at = now()
  WHERE id = p_option_value_id;
  -- Rename existing profile choices too; deactivation alone does not rewrite profiles.
  IF lower(btrim(v_old_label)) <> lower(btrim(p_label)) THEN
    IF v_option_set_key = 'profession' THEN
      UPDATE public.profiles SET profession = btrim(p_label), updated_at = now()
      WHERE lower(btrim(coalesce(profession,''))) = lower(btrim(v_old_label));
    ELSIF v_option_set_key = 'education' THEN
      UPDATE public.profiles SET education = btrim(p_label), updated_at = now()
      WHERE lower(btrim(coalesce(education,''))) = lower(btrim(v_old_label));
    ELSIF v_option_set_key = 'city' THEN
      UPDATE public.profiles SET city = btrim(p_label), updated_at = now()
      WHERE lower(btrim(coalesce(city,''))) = lower(btrim(v_old_label))
        AND btrim(coalesce(state,'')) = btrim(coalesce(v_scope_key,''));
    END IF;
  END IF;
  -- Update a user's saved future selection labels. Existing daily rows keep their immutable snapshots.
  EXECUTE 'UPDATE public.devotee_saved_sadhana_items
           SET label_snapshot = (SELECT label FROM public.option_values WHERE id = $1),
               updated_at = now()
           WHERE option_value_id = $1'
    USING p_option_value_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_set_catalog_option(uuid,text,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_admin_set_catalog_option(uuid,text,boolean) TO authenticated;

-- Keep the D1 donation-purpose picker in sync with the generic option catalogue.
-- This stores only the purpose label; no additional donor data is introduced.
CREATE OR REPLACE FUNCTION public.my_sadhna_mirror_donation_purpose_option()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.option_set_key = 'donation_purpose'
     AND (OLD.label IS DISTINCT FROM NEW.label OR (OLD.is_active AND NOT NEW.is_active)) THEN
    UPDATE public.donation_purposes SET is_active=false
    WHERE purpose_name=OLD.label;
  END IF;
  IF NEW.option_set_key = 'donation_purpose' THEN
    INSERT INTO public.donation_purposes(purpose_name,is_active,created_by_user_id)
    VALUES(NEW.label,NEW.is_active,NEW.created_by_user_id)
    ON CONFLICT(purpose_name) DO UPDATE SET is_active=EXCLUDED.is_active;
  END IF;
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS my_sadhna_mirror_donation_purpose_option ON public.option_values;
CREATE TRIGGER my_sadhna_mirror_donation_purpose_option
AFTER INSERT OR UPDATE ON public.option_values
FOR EACH ROW EXECUTE FUNCTION public.my_sadhna_mirror_donation_purpose_option();

-- Import any previously captured donation purposes into the private generic catalogue.
-- Normal users cannot read or add to this option group (D1).
INSERT INTO public.option_values(option_set_key,scope_key,label,source,is_active,created_by_user_id)
SELECT 'donation_purpose','',purpose_name,
       CASE WHEN created_by_user_id IS NULL THEN 'system' ELSE 'user_other' END,
       is_active,created_by_user_id
FROM public.donation_purposes
ON CONFLICT(option_set_key,scope_key,normalized_label)
DO UPDATE SET is_active=EXCLUDED.is_active;

-- 3. Personal, reusable list of book/seva items for each devotee.
CREATE TABLE IF NOT EXISTS public.devotee_saved_sadhana_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE CASCADE,
  item_type text NOT NULL CHECK (item_type IN ('book','seva')),
  option_value_id uuid NOT NULL REFERENCES public.option_values(id) ON DELETE RESTRICT,
  label_snapshot text NOT NULL,
  sort_order integer NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true,
  created_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(devotee_id, item_type, option_value_id)
);
CREATE INDEX IF NOT EXISTS devotee_saved_sadhana_items_active_idx
  ON public.devotee_saved_sadhana_items(devotee_id, item_type, sort_order)
  WHERE is_active = true;

-- 4. Itemized daily record. Snapshot text protects old history when a global option is renamed/retired.
CREATE TABLE IF NOT EXISTS public.devotee_sadhana_entry_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sadhana_entry_id uuid NOT NULL REFERENCES public.sadhana_entries(id) ON DELETE CASCADE,
  devotee_id uuid NOT NULL REFERENCES public.devotees(id) ON DELETE RESTRICT,
  item_type text NOT NULL CHECK (item_type IN ('book','seva')),
  option_value_id uuid NULL REFERENCES public.option_values(id) ON DELETE SET NULL,
  label_snapshot text NOT NULL CHECK (length(btrim(label_snapshot)) > 0),
  duration_minutes integer NOT NULL DEFAULT 0 CHECK (duration_minutes >= 0),
  recorded_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS devotee_sadhana_entry_item_option_uq
  ON public.devotee_sadhana_entry_items(sadhana_entry_id, item_type, option_value_id)
  WHERE option_value_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS devotee_sadhana_entry_items_devotee_date_idx
  ON public.devotee_sadhana_entry_items(devotee_id, sadhana_entry_id, item_type);

-- Preserve older aggregate reading/seva values as explicit historic rows rather than dropping totals.
INSERT INTO public.devotee_sadhana_entry_items(
  sadhana_entry_id, devotee_id, item_type, label_snapshot, duration_minutes, recorded_by_user_id
)
SELECT se.id, se.devotee_id, 'book', 'Previously recorded book reading', se.sp_book_reading_minutes, se.recorded_by
FROM public.sadhana_entries se
WHERE coalesce(se.sp_book_reading_minutes,0) > 0
  AND NOT EXISTS (SELECT 1 FROM public.devotee_sadhana_entry_items x WHERE x.sadhana_entry_id=se.id AND x.item_type='book');
INSERT INTO public.devotee_sadhana_entry_items(
  sadhana_entry_id, devotee_id, item_type, label_snapshot, duration_minutes, recorded_by_user_id
)
SELECT se.id, se.devotee_id, 'seva', 'Previously recorded seva', se.seva_minutes, se.recorded_by
FROM public.sadhana_entries se
WHERE coalesce(se.seva_minutes,0) > 0
  AND NOT EXISTS (SELECT 1 FROM public.devotee_sadhana_entry_items x WHERE x.sadhana_entry_id=se.id AND x.item_type='seva');

ALTER TABLE public.devotee_saved_sadhana_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.devotee_sadhana_entry_items ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS my_sadhna_saved_items_read_scope ON public.devotee_saved_sadhana_items;
DROP POLICY IF EXISTS my_sadhna_saved_items_write_scope ON public.devotee_saved_sadhana_items;
DROP POLICY IF EXISTS my_sadhna_daily_items_read_scope ON public.devotee_sadhana_entry_items;
CREATE POLICY my_sadhna_saved_items_read_scope ON public.devotee_saved_sadhana_items
  FOR SELECT TO authenticated USING (
    devotee_id = public.my_sadhna_current_devotee_id()
    OR public.my_sadhna_can_access_devotee(devotee_id, 'sadhana.view')
  );
CREATE POLICY my_sadhna_saved_items_write_scope ON public.devotee_saved_sadhana_items
  FOR ALL TO authenticated USING (
    devotee_id = public.my_sadhna_current_devotee_id()
    OR public.my_sadhna_can_record_sadhana(devotee_id)
    OR public.my_sadhna_is_super_admin()
  ) WITH CHECK (
    devotee_id = public.my_sadhna_current_devotee_id()
    OR public.my_sadhna_can_record_sadhana(devotee_id)
    OR public.my_sadhna_is_super_admin()
  );
CREATE POLICY my_sadhna_daily_items_read_scope ON public.devotee_sadhana_entry_items
  FOR SELECT TO authenticated USING (
    devotee_id = public.my_sadhna_current_devotee_id()
    OR public.my_sadhna_can_access_devotee(devotee_id, 'sadhana.view')
  );
REVOKE ALL ON public.devotee_saved_sadhana_items, public.devotee_sadhana_entry_items FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.devotee_saved_sadhana_items TO authenticated;
GRANT SELECT ON public.devotee_sadhana_entry_items TO authenticated;

-- Save a personal book/seva selection. It remains in the devotee's form until the devotee removes it.
CREATE OR REPLACE FUNCTION public.my_sadhna_save_personal_sadhana_item(
  p_item_type text,
  p_option_value_id uuid,
  p_devotee_id uuid DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_devotee uuid; v_label text; v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.' USING ERRCODE='42501'; END IF;
  v_devotee := coalesce(p_devotee_id, public.my_sadhna_current_devotee_id());
  IF v_devotee IS NULL THEN RAISE EXCEPTION 'Devotee identity is unavailable.'; END IF;
  IF v_devotee <> public.my_sadhna_current_devotee_id()
     AND NOT public.my_sadhna_can_record_sadhana(v_devotee)
     AND NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'You cannot manage Sadhana selections for this devotee.' USING ERRCODE='42501';
  END IF;
  IF p_item_type NOT IN ('book','seva') THEN RAISE EXCEPTION 'Unsupported Sadhana item type.'; END IF;
  SELECT label INTO v_label FROM public.option_values
  WHERE id=p_option_value_id AND option_set_key=p_item_type AND is_active=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'The selected option is no longer active.'; END IF;
  INSERT INTO public.devotee_saved_sadhana_items(devotee_id,item_type,option_value_id,label_snapshot,created_by_user_id)
  VALUES(v_devotee,p_item_type,p_option_value_id,v_label,auth.uid())
  ON CONFLICT(devotee_id,item_type,option_value_id) DO UPDATE
    SET is_active=true,label_snapshot=EXCLUDED.label_snapshot,updated_at=now();
  SELECT id INTO v_id FROM public.devotee_saved_sadhana_items
  WHERE devotee_id=v_devotee AND item_type=p_item_type AND option_value_id=p_option_value_id;
  RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_save_personal_sadhana_item(text,uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_save_personal_sadhana_item(text,uuid,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.my_sadhna_remove_personal_sadhana_item(
  p_saved_item_id uuid,
  p_devotee_id uuid DEFAULT NULL
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE v_devotee uuid;
BEGIN
  v_devotee := coalesce(p_devotee_id, public.my_sadhna_current_devotee_id());
  IF v_devotee <> public.my_sadhna_current_devotee_id()
     AND NOT public.my_sadhna_can_record_sadhana(v_devotee)
     AND NOT public.my_sadhna_is_super_admin() THEN
    RAISE EXCEPTION 'You cannot change this devotee''s saved Sadhana items.' USING ERRCODE='42501';
  END IF;
  UPDATE public.devotee_saved_sadhana_items
  SET is_active=false, updated_at=now()
  WHERE id=p_saved_item_id AND devotee_id=v_devotee;
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_remove_personal_sadhana_item(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_remove_personal_sadhana_item(uuid,uuid) TO authenticated;

-- Save a whole day's selected books/sevas as one atomic operation and recalculate daily totals.
CREATE OR REPLACE FUNCTION public.my_sadhna_save_daily_sadhana_items(
  p_sadhana_entry_id uuid,
  p_items jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_entry public.sadhana_entries%ROWTYPE;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  v_row jsonb;
  v_type text;
  v_option_id uuid;
  v_label text;
  v_minutes integer;
  v_book_minutes integer;
  v_seva_minutes integer;
  v_seva_sp numeric(12,2);
  v_score numeric(12,2);
  v_old_items jsonb := '[]'::jsonb;
  v_old_label text;
  v_client_label text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.' USING ERRCODE='42501'; END IF;
  SELECT * INTO v_entry FROM public.sadhana_entries WHERE id=p_sadhana_entry_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Sadhana entry not found.'; END IF;

  IF v_entry.devotee_id = public.my_sadhna_current_devotee_id()
     AND NOT public.my_sadhna_is_super_admin() THEN
    IF v_entry.entry_date < v_today - 1 OR v_entry.entry_date > v_today THEN
      RAISE EXCEPTION 'Self-entry is limited to today and yesterday.' USING ERRCODE='42501';
    END IF;
  ELSE
    IF NOT public.my_sadhna_can_record_sadhana(v_entry.devotee_id)
       AND NOT public.my_sadhna_is_super_admin() THEN
      RAISE EXCEPTION 'You cannot record Sadhana for this devotee.' USING ERRCODE='42501';
    END IF;
    IF v_entry.entry_date > v_today THEN RAISE EXCEPTION 'Future Sadhana is not allowed.'; END IF;
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'item_type',item_type,
    'option_value_id',option_value_id,
    'label_snapshot',label_snapshot
  )), '[]'::jsonb)
  INTO v_old_items
  FROM public.devotee_sadhana_entry_items
  WHERE sadhana_entry_id=p_sadhana_entry_id;

  DELETE FROM public.devotee_sadhana_entry_items WHERE sadhana_entry_id=p_sadhana_entry_id;
  FOR v_row IN SELECT value FROM jsonb_array_elements(coalesce(p_items,'[]'::jsonb))
  LOOP
    v_type := v_row->>'item_type';
    v_option_id := nullif(v_row->>'option_value_id','')::uuid;
    v_minutes := greatest(coalesce(nullif(v_row->>'duration_minutes','')::integer,0),0);
    v_client_label := nullif(btrim(v_row->>'label_snapshot'),'');
    IF v_type NOT IN ('book','seva') OR v_option_id IS NULL THEN
      RAISE EXCEPTION 'Each daily book/seva item must have a valid catalogue option.';
    END IF;
    SELECT old_item.item->>'label_snapshot' INTO v_old_label
    FROM jsonb_array_elements(v_old_items) AS old_item(item)
    WHERE old_item.item->>'item_type'=v_type
      AND old_item.item->>'option_value_id'=v_option_id::text
    LIMIT 1;
    SELECT label INTO v_label FROM public.option_values
    WHERE id=v_option_id AND option_set_key=v_type AND is_active=true;
    IF NOT FOUND THEN
      IF v_old_label IS NULL AND v_client_label IS NULL THEN
        RAISE EXCEPTION 'A selected book/seva is no longer active.';
      END IF;
      v_label := coalesce(v_old_label,v_client_label);
    ELSE
      -- The daily record keeps the label that was current when it was first recorded.
      v_label := coalesce(v_old_label,v_label);
    END IF;
    INSERT INTO public.devotee_sadhana_entry_items(
      sadhana_entry_id,devotee_id,item_type,option_value_id,label_snapshot,duration_minutes,recorded_by_user_id
    ) VALUES (
      p_sadhana_entry_id,v_entry.devotee_id,v_type,v_option_id,v_label,v_minutes,auth.uid()
    );
    IF EXISTS (SELECT 1 FROM public.option_values ov
               WHERE ov.id=v_option_id AND ov.option_set_key=v_type AND ov.is_active=true) THEN
      INSERT INTO public.devotee_saved_sadhana_items(
        devotee_id,item_type,option_value_id,label_snapshot,created_by_user_id
      ) VALUES (v_entry.devotee_id,v_type,v_option_id,v_label,auth.uid())
      ON CONFLICT(devotee_id,item_type,option_value_id) DO UPDATE
        SET is_active=true,label_snapshot=(SELECT label FROM public.option_values WHERE id=v_option_id),updated_at=now();
    END IF;
  END LOOP;

  SELECT coalesce(sum(duration_minutes) FILTER (WHERE item_type='book'),0)::integer,
         coalesce(sum(duration_minutes) FILTER (WHERE item_type='seva'),0)::integer
    INTO v_book_minutes,v_seva_minutes
  FROM public.devotee_sadhana_entry_items WHERE sadhana_entry_id=p_sadhana_entry_id;

  UPDATE public.sadhana_entries
  SET sp_book_reading_minutes=v_book_minutes,
      seva_minutes=v_seva_minutes,
      modified_by=auth.uid(),
      last_modified_timestamp=now()
  WHERE id=p_sadhana_entry_id;

  SELECT coalesce(seva_sp,0),coalesce(calculated_score,0)
  INTO v_seva_sp,v_score FROM public.sadhana_entries WHERE id=p_sadhana_entry_id;
  RETURN jsonb_build_object(
    'book_minutes',v_book_minutes,
    'seva_minutes',v_seva_minutes,
    'seva_sp',v_seva_sp,
    'calculated_score',v_score
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_save_daily_sadhana_items(uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_save_daily_sadhana_items(uuid,jsonb) TO authenticated;


-- Database SP calculation matches the live preview, including seva and streak-freeze Japa.
CREATE OR REPLACE FUNCTION public.calculate_sadhana_sp()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_japa_sp numeric(12,2) := 0;
  v_reading_sp numeric(12,2) := 0;
  v_hearing_sp numeric(12,2) := 0;
  v_shloka_sp numeric(12,2) := 0;
  v_seva_sp numeric(12,2) := 0;
  v_seva_points numeric(12,2) := 25;
  v_seva_unit integer := 30;
BEGIN
  IF coalesce(NEW.is_streak_freeze, false) THEN
    v_japa_sp := 50.00;
  ELSIF coalesce(NEW.wake_up_time_recorded, true)
        AND coalesce(NEW.chanting_rounds, 0) >= 16
        AND NEW.wake_up_time <= '04:30:00'::time THEN
    v_japa_sp := 100.00;
  ELSE
    v_japa_sp := LEAST(coalesce(NEW.chanting_rounds, 0) * 4.375, 70.00);
  END IF;

  v_reading_sp := (coalesce(NEW.sp_book_reading_minutes, 0) / 30.0) * 25.00;
  v_hearing_sp := ((coalesce(NEW.sp_lecture_hearing_minutes, 0) + coalesce(NEW.other_hearing_minutes, 0)) / 30.0) * 25.00;
  v_shloka_sp := coalesce(NEW.shlokas_memorized, 0) * 50.00;

  SELECT points_per_unit, unit_minutes
    INTO v_seva_points, v_seva_unit
  FROM public.sadhana_scoring_rules
  WHERE rule_code = 'seva_duration' AND is_active = true;
  v_seva_points := coalesce(v_seva_points, 25.00);
  v_seva_unit := greatest(coalesce(v_seva_unit, 30), 1);
  v_seva_sp := (coalesce(NEW.seva_minutes, 0)::numeric / v_seva_unit) * v_seva_points;

  NEW.seva_sp := round(v_seva_sp, 2);
  NEW.calculated_score := round(v_japa_sp + v_reading_sp + v_hearing_sp + v_shloka_sp + v_seva_sp, 2);
  NEW.last_modified_timestamp := timezone('utc'::text, now());
  RETURN NEW;
END;
$function$;

-- Staff with sadhana.record_assisted may create/correct any past date in their assigned scope.
-- Self-service remains limited to today and yesterday. Future records are never accepted.
CREATE OR REPLACE FUNCTION public.my_sadhna_guard_sadhana_entry()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_account_user_id uuid;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF auth.uid() IS NULL
     OR current_setting('request.jwt.claim.role', true) = 'service_role'
     OR current_setting('my_sadhna.account_link_sync', true) = 'on' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.devotee_id IS DISTINCT FROM OLD.devotee_id
       OR NEW.entry_date IS DISTINCT FROM OLD.entry_date THEN
      RAISE EXCEPTION 'A Sadhana record cannot be moved to another devotee or date.' USING ERRCODE = '42501';
    END IF;
    NEW.entry_source := OLD.entry_source;
  END IF;

  SELECT account_user_id INTO v_account_user_id
  FROM public.devotees WHERE id = NEW.devotee_id;

  IF v_account_user_id = auth.uid() AND NOT public.my_sadhna_is_super_admin() THEN
    IF NEW.entry_date < v_today - 1 OR NEW.entry_date > v_today THEN
      RAISE EXCEPTION 'Devotees can submit or edit only today and yesterday.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'INSERT' THEN NEW.entry_source := 'self'; END IF;
  ELSE
    IF NEW.entry_date > v_today THEN
      RAISE EXCEPTION 'Future Sadhana dates cannot be submitted.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.my_sadhna_is_super_admin()
       AND NOT public.my_sadhna_can_record_sadhana(NEW.devotee_id) THEN
      RAISE EXCEPTION 'You do not have permission to record Sadhana for this devotee.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'INSERT' THEN NEW.entry_source := 'assisted'; END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- Ensure SP calculation runs on every insert/update after the Phase A formula replacement.
DROP TRIGGER IF EXISTS trg_calculate_sadhana_sp ON public.sadhana_entries;
DROP TRIGGER IF EXISTS my_sadhna_calculate_sadhana_sp ON public.sadhana_entries;
CREATE TRIGGER my_sadhna_calculate_sadhana_sp
BEFORE INSERT OR UPDATE
ON public.sadhana_entries
FOR EACH ROW EXECUTE FUNCTION public.calculate_sadhana_sp();

-- Privileges: detail rows are read-only to clients; writes go through audited RPCs.
REVOKE ALL ON FUNCTION public.my_sadhna_add_catalog_option(text,text,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_admin_set_catalog_option(uuid,text,boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_save_personal_sadhana_item(text,uuid,uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_remove_personal_sadhana_item(uuid,uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_sadhna_save_daily_sadhana_items(uuid,jsonb) FROM PUBLIC, anon;

DO $verify$
DECLARE v_sets integer; v_books integer; v_sevas integer; v_saved boolean; v_items boolean;
BEGIN
  SELECT count(*) INTO v_sets FROM public.option_sets WHERE is_active=true;
  SELECT count(*) INTO v_books FROM public.option_values WHERE option_set_key='book' AND is_active=true;
  SELECT count(*) INTO v_sevas FROM public.option_values WHERE option_set_key='seva' AND is_active=true;
  SELECT to_regclass('public.devotee_saved_sadhana_items') IS NOT NULL,
         to_regclass('public.devotee_sadhana_entry_items') IS NOT NULL
  INTO v_saved,v_items;
  IF v_sets < 8 OR v_books < 20 OR v_sevas < 20 OR NOT v_saved OR NOT v_items THEN
    RAISE EXCEPTION 'Phase B verification failed. Catalogue or Sadhana item tables are incomplete.';
  END IF;
END;
$verify$;

COMMIT;

SELECT jsonb_pretty(jsonb_build_object(
  'phase_b_catalogue', 'completed',
  'active_option_sets', (SELECT count(*) FROM public.option_sets WHERE is_active),
  'active_book_options', (SELECT count(*) FROM public.option_values WHERE option_set_key='book' AND is_active),
  'active_seva_options', (SELECT count(*) FROM public.option_values WHERE option_set_key='seva' AND is_active),
  'saved_personal_items_table', to_regclass('public.devotee_saved_sadhana_items') IS NOT NULL,
  'daily_item_history_table', to_regclass('public.devotee_sadhana_entry_items') IS NOT NULL,
  'global_other_option_submission', to_regprocedure('public.my_sadhna_add_catalog_option(text,text,text)') IS NOT NULL,
  'super_admin_catalog_manager', to_regprocedure('public.my_sadhna_admin_set_catalog_option(uuid,text,boolean)') IS NOT NULL,
  'daily_item_save_rpc', to_regprocedure('public.my_sadhna_save_daily_sadhana_items(uuid,jsonb)') IS NOT NULL,
  'permission_gated_option_sets', (SELECT count(*) FROM public.option_sets WHERE required_permission_code IS NOT NULL),
  'sadhana_guard_function_present', to_regprocedure('public.my_sadhna_guard_sadhana_entry()') IS NOT NULL
)) AS phase_b_verification;
