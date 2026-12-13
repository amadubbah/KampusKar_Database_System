/* =====================================================================
   PART 9 - INDEXES
   Primary keys and UNIQUE columns are indexed automatically.
   These extra indexes speed up the searches the app runs most often.
   ===================================================================== */
CREATE INDEX idx_rides_status           ON rides (status);
CREATE INDEX idx_rides_driver           ON rides (driver_id, status);
CREATE INDEX idx_rides_requested_at     ON rides (requested_at DESC);
CREATE INDEX idx_rides_shared_departure ON rides (campus_id, type_id, scheduled_for) WHERE ride_type = 'Shared';
CREATE INDEX idx_ride_passengers_pass   ON ride_passengers (passenger_id);
CREATE INDEX idx_complaints_status      ON complaints (status);
CREATE INDEX idx_expenses_vehicle_date  ON vehicle_expenses (vehicle_id, expense_date);
CREATE INDEX idx_drivers_online         ON drivers (rating_avg DESC) WHERE is_online AND approval_status = 'Approved';
CREATE INDEX idx_sms_status             ON sms_outbox (status);

-- A driver can drive only one vehicle at a time, and a vehicle can have only one driver at a time
CREATE UNIQUE INDEX ux_assignment_active_driver  ON driver_assignments (driver_id)  WHERE end_date IS NULL;
CREATE UNIQUE INDEX ux_assignment_active_vehicle ON driver_assignments (vehicle_id) WHERE end_date IS NULL;

-- Show how PostgreSQL uses an index to find live rides by status.
-- With few rows PostgreSQL prefers to read the whole table (Seq Scan),
-- so sequential scans are switched off for a moment to show the index being used.
SET enable_seqscan = OFF;
EXPLAIN SELECT ride_code, status FROM rides WHERE status = 'Requested';
SET enable_seqscan = ON;
