/* =====================================================================
   PART 4 - UPDATE STATEMENTS
   ===================================================================== */

-- 4.1 Work out every driver's average rating and number of ratings
--     (a rating belongs to a ride, and the ride gives the driver)
UPDATE drivers d
SET rating_avg   = s.avg_stars,
    rating_count = s.n
FROM (
    SELECT r.driver_id, ROUND(AVG(rt.stars), 2) AS avg_stars, COUNT(*) AS n
    FROM ratings rt
    JOIN rides r ON rt.ride_id = r.ride_id
    GROUP BY r.driver_id
) s
WHERE d.driver_id = s.driver_id;

-- 4.2 A suspended driver's user account is also suspended
UPDATE users u
SET account_status = 'Suspended'
FROM drivers d
WHERE u.user_id = d.driver_id
  AND d.approval_status = 'Suspended';

-- 4.3 A passenger changed phone number
UPDATE users
SET phone = '078300199'
WHERE full_name = 'Fatu Kanneh';

-- 4.4 A taxi's insurance was renewed for another year
UPDATE vehicles
SET insurance_expiry = '2027-12-31'
WHERE registration_no = 'AKT 765';

-- 4.5 The coordinator takes the open app complaint and starts investigating
UPDATE complaints
SET status = 'Investigating',
    handled_by = (SELECT user_id FROM users WHERE full_name = 'Mariama Sesay')
WHERE category = 'App Problem' AND status = 'Open';
