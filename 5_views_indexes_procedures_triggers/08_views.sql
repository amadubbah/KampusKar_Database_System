/* =====================================================================
   PART 8 - VIEWS
   ===================================================================== */

-- 8.1 Every ride with its campus, pickup, destination, vehicle, driver and passengers
CREATE OR REPLACE VIEW v_ride_details AS
SELECT r.ride_id, r.ride_code, r.ride_type, r.status, c.campus_code, r.pickup_location AS pickup,
       r.dropoff_location AS destination, r.distance_km, vt.type_name AS vehicle_type,
       v.registration_no, du.full_name AS driver_name, du.phone AS driver_phone, d.rating_avg AS driver_rating,
       r.scheduled_for, fn_departure_slot(r.scheduled_for) AS departure_slot,
       r.estimated_fare, r.final_fare, fn_seats_booked(r.ride_id) AS seats_booked,
       (SELECT STRING_AGG(u.full_name, ', ' ORDER BY u.full_name)
          FROM ride_passengers rp JOIN users u ON rp.passenger_id = u.user_id
         WHERE rp.ride_id = r.ride_id) AS passengers,
       r.requested_at, r.accepted_at, r.started_at, r.completed_at, r.cancelled_at, r.cancel_reason,
       ROUND(EXTRACT(EPOCH FROM (r.accepted_at - r.requested_at)) / 60, 1) AS wait_minutes,
       r.driver_id, r.vehicle_id, r.type_id, r.campus_id, r.pickup_point_id, r.route_id
FROM rides r
JOIN campuses c        ON r.campus_id = c.campus_id
JOIN vehicle_types vt  ON r.type_id = vt.type_id
LEFT JOIN vehicles v   ON r.vehicle_id = v.vehicle_id
LEFT JOIN drivers d    ON r.driver_id = d.driver_id
LEFT JOIN users du     ON r.driver_id = du.user_id;

-- 8.2 Drivers who can receive a booking right now (used for matching)
CREATE OR REPLACE VIEW v_available_drivers AS
SELECT d.driver_id, u.full_name, u.phone, u.campus_id, d.rating_avg, d.rating_count,
       v.vehicle_id, v.registration_no, v.type_id, vt.type_name, vt.max_passengers, v.supply_model
FROM drivers d
JOIN users u               ON d.driver_id = u.user_id
JOIN driver_assignments da ON d.driver_id = da.driver_id AND da.end_date IS NULL
JOIN vehicles v            ON da.vehicle_id = v.vehicle_id
JOIN vehicle_types vt      ON v.type_id = vt.type_id
WHERE d.approval_status = 'Approved'
  AND d.is_online
  AND u.account_status = 'Active'
  AND v.approval_status = 'Approved'
  AND v.insurance_expiry  >= CURRENT_DATE
  AND v.roadworthy_expiry >= CURRENT_DATE
  AND NOT EXISTS (                       -- not busy with a ride that is happening now
      SELECT 1 FROM rides r
      WHERE r.driver_id = d.driver_id
        AND (r.status = 'In Progress'
             OR (r.status = 'Accepted'
                 AND (r.scheduled_for IS NULL OR r.scheduled_for <= NOW() + INTERVAL '30 minutes'))));

-- 8.3 The departure board: shared 'board and go' rides leaving campus soon
CREATE OR REPLACE VIEW v_departure_board AS
SELECT r.ride_id, r.ride_code, r.scheduled_for, fn_departure_slot(r.scheduled_for) AS slot,
       c.campus_code, r.pickup_location AS pickup, r.dropoff_location AS destination, vt.type_name AS vehicle_type,
       COALESCE(v.registration_no, '-') AS registration_no, COALESCE(du.full_name, 'Finding a driver') AS driver_name,
       fn_seats_booked(r.ride_id) AS seats_booked, vt.max_passengers AS capacity,
       r.estimated_fare AS total_fare,
       ROUND(r.estimated_fare / GREATEST(fn_seats_booked(r.ride_id), 1), 2) AS share_now,
       ROUND(r.estimated_fare / vt.max_passengers, 2) AS share_if_full,
       CASE WHEN r.status = 'In Progress' THEN 'Departed'
            WHEN r.status = 'Accepted' AND r.scheduled_for <= NOW() + INTERVAL '30 minutes' THEN 'Boarding'
            WHEN r.status = 'Accepted' THEN 'Driver confirmed'
            ELSE 'Finding a driver' END AS board_status,
       r.status
FROM rides r
JOIN campuses c       ON r.campus_id = c.campus_id
JOIN vehicle_types vt ON r.type_id = vt.type_id
LEFT JOIN vehicles v  ON r.vehicle_id = v.vehicle_id
LEFT JOIN users du    ON r.driver_id = du.user_id
WHERE r.ride_type = 'Shared'
  AND r.status IN ('Requested', 'Accepted', 'In Progress')
  AND r.scheduled_for >= NOW() - INTERVAL '1 hour';

-- 8.4 Commission owed by each independent driver (5% of rides minus what was settled)
CREATE OR REPLACE VIEW v_commission_owed AS
SELECT d.driver_id, u.full_name, u.phone,
       COALESCE(e.commission, 0)                              AS total_commission,
       COALESCE(s.paid, 0)                                    AS total_settled,
       COALESCE(e.commission, 0) - COALESCE(s.paid, 0)        AS balance_owed
FROM drivers d
JOIN users u ON d.driver_id = u.user_id
LEFT JOIN (SELECT r.driver_id, SUM(re.company_amount) AS commission
           FROM ride_earnings re JOIN rides r ON re.ride_id = r.ride_id
           WHERE re.model_name = 'Independent' GROUP BY r.driver_id) e ON e.driver_id = d.driver_id
LEFT JOIN (SELECT driver_id, SUM(amount_paid) AS paid
           FROM commission_settlements GROUP BY driver_id) s ON s.driver_id = d.driver_id
WHERE d.employment_type = 'Independent';

-- 8.5 Driver performance (report section 8: ratings, completed requests, complaints, earnings)
CREATE OR REPLACE VIEW v_driver_performance AS
SELECT d.driver_id, u.full_name, u.phone, d.employment_type, d.approval_status, d.is_online,
       v.registration_no, vt.type_name AS vehicle_type, v.supply_model,
       d.rating_avg, d.rating_count,
       COUNT(r.ride_id) FILTER (WHERE r.status = 'Completed')                            AS completed_rides,
       COUNT(r.ride_id) FILTER (WHERE r.status = 'Cancelled')                            AS cancelled_rides,
       COALESCE(SUM(re.gross_fare), 0)                                                   AS fares_collected,
       COALESCE(SUM(re.driver_amount), 0)                                                AS driver_earnings,
       (SELECT COUNT(*) FROM complaints cp JOIN rides r2 ON cp.ride_id = r2.ride_id
         WHERE r2.driver_id = d.driver_id)                                               AS complaints,
       COALESCE((SELECT balance_owed FROM v_commission_owed co WHERE co.driver_id = d.driver_id), 0) AS commission_owed
FROM drivers d
JOIN users u                    ON d.driver_id = u.user_id
LEFT JOIN driver_assignments da ON d.driver_id = da.driver_id AND da.end_date IS NULL
LEFT JOIN vehicles v            ON da.vehicle_id = v.vehicle_id
LEFT JOIN vehicle_types vt      ON v.type_id = vt.type_id
LEFT JOIN rides r               ON r.driver_id = d.driver_id
LEFT JOIN ride_earnings re      ON re.ride_id = r.ride_id
GROUP BY d.driver_id, u.full_name, u.phone, d.employment_type, d.approval_status, d.is_online,
         v.registration_no, vt.type_name, v.supply_model, d.rating_avg, d.rating_count;

-- 8.6 Monthly income and costs of each partnership and company-owned vehicle
CREATE OR REPLACE VIEW v_vehicle_monthly_profit AS
WITH income AS (
    SELECT r.vehicle_id, DATE_TRUNC('month', r.completed_at)::DATE AS month,
           COUNT(*) AS rides, SUM(re.gross_fare) AS gross_fare,
           SUM(re.owner_amount) AS owner_share, SUM(re.company_amount) AS kampuskar_share
    FROM ride_earnings re JOIN rides r ON re.ride_id = r.ride_id
    GROUP BY r.vehicle_id, DATE_TRUNC('month', r.completed_at)
), costs AS (
    SELECT vehicle_id, DATE_TRUNC('month', expense_date)::DATE AS month, SUM(amount) AS expenses
    FROM vehicle_expenses GROUP BY vehicle_id, DATE_TRUNC('month', expense_date)
)
SELECT v.registration_no, vt.type_name, v.supply_model, COALESCE(i.month, c.month) AS month,
       COALESCE(i.rides, 0) AS rides, COALESCE(i.gross_fare, 0) AS gross_fare,
       COALESCE(i.owner_share, 0) AS owner_share, COALESCE(i.kampuskar_share, 0) AS kampuskar_share,
       COALESCE(c.expenses, 0) AS expenses,
       COALESCE(i.kampuskar_share, 0) - COALESCE(c.expenses, 0) AS profit
FROM vehicles v
JOIN vehicle_types vt ON v.type_id = vt.type_id
JOIN income i ON i.vehicle_id = v.vehicle_id
FULL JOIN costs c ON c.vehicle_id = i.vehicle_id AND c.month = i.month
WHERE v.supply_model IN ('Partnership', 'Company');

-- 8.7 Revenue by supply model and month (the three models tracked separately)
CREATE OR REPLACE VIEW v_revenue_by_model AS
SELECT DATE_TRUNC('month', r.completed_at)::DATE AS month, re.model_name,
       COUNT(*) AS rides, SUM(re.gross_fare) AS gross_fare, SUM(re.driver_amount) AS to_drivers,
       SUM(re.owner_amount) AS to_owners, SUM(re.company_amount) AS to_kampuskar
FROM ride_earnings re
JOIN rides r ON re.ride_id = r.ride_id
GROUP BY DATE_TRUNC('month', r.completed_at), re.model_name;

-- 8.8 Drivers and vehicles waiting for an administrator's check
CREATE OR REPLACE VIEW v_pending_approvals AS
SELECT 'Driver' AS item, d.driver_id AS item_id, u.full_name AS name, d.licence_no AS document,
       u.created_at::DATE AS submitted
FROM drivers d JOIN users u ON d.driver_id = u.user_id
WHERE d.approval_status = 'Pending'
UNION ALL
SELECT 'Vehicle', v.vehicle_id, v.registration_no || ' (' || vt.type_name || ', ' || v.supply_model || ')',
       'Insurance to ' || TO_CHAR(v.insurance_expiry, 'DD Mon YYYY'), NULL
FROM vehicles v JOIN vehicle_types vt ON v.type_id = vt.type_id
WHERE v.approval_status = 'Pending';
