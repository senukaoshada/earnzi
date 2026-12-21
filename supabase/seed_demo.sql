-- ============================================================================
-- EarnZI — Optional Admin Promotion & Sample Sri Lankan Shifts Helper
-- Run AFTER creating your first account in Supabase Auth!
-- ============================================================================

-- 1. Promote YOUR account to Admin (senukaoshada777@gmail.com):
-- update public.profiles
-- set role = 'admin', is_verified = true, verification_status = 'approved'
-- where email = 'senukaoshada777@gmail.com';

-- 2. Insert sample shifts under your account (uncomment & replace YOUR_USER_UUID):
/*
insert into public.shifts (
  employer_id, title, category, work_mode, venue_name, city, address,
  shift_date, start_time, end_time, duration_hours,
  pay_rate_type, pay_amount, hourly_rate, slots_total,
  meals_included, transport_allowance, instant_payout, is_urgent,
  description, requirements, status
) values
(
  'YOUR_USER_UUID',
  'Event Crew - BMICH',
  'Events', 'physical',
  'BMICH (Sirimavo Bandaranaike Hall)', 'Colombo', 'Bauddhaloka Mawatha, Colombo 07',
  current_date + 1, '5:00 PM', '10:00 PM', 5.0,
  'fixed', 2500, 500, 5,
  true, true, true, true,
  'Assisting with venue setup, attendee registration, and ushering for an international conference.',
  'Smart casual attire, punctual, fluent in English/Sinhala. University students welcome!',
  'open'
),
(
  'YOUR_USER_UUID',
  'Retail Cashier - Crescat',
  'Retail', 'physical',
  'Crescat Boulevard', 'Colombo', 'Galle Road, Kollupitiya',
  current_date + 1, '10:00 AM', '5:00 PM', 7.0,
  'fixed', 3000, 430, 2,
  true, false, false, false,
  'Operating POS billing counter and assisting walk-in shoppers during weekend sale.',
  'Basic computer/POS familiarity, friendly attitude, neat appearance.',
  'open'
),
(
  'YOUR_USER_UUID',
  'Cafe Barista - Nugegoda',
  'Cafe', 'physical',
  'Coffee Bean & Tea Leaf, Nugegoda', 'Nugegoda', 'High Level Road, Nugegoda',
  current_date + 2, '8:00 AM', '4:00 PM', 8.0,
  'fixed', 3200, 400, 3,
  true, true, true, false,
  'Preparing espresso beverages, counter service, and maintaining clean cafe bar area.',
  'Prior cafe or customer service experience preferred. Training provided for fast learners.',
  'open'
),
(
  'YOUR_USER_UUID',
  'Canva Social Media Poster Pack',
  'Online', 'online',
  'Remote (Work from Home)', 'Colombo', 'Online Submission',
  current_date + 3, 'Flexible', 'Flexible', 4.0,
  'fixed', 2000, 500, 1,
  false, false, true, false,
  'Design 5 clean Instagram/WhatsApp promotional flyers for a local clothing brand.',
  'Canva Pro or Figma skills. Share 2 sample designs when applying.',
  'open'
);
*/
