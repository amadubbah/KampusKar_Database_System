# KampusKar database - test results

Database: `kampuskar_db` on PostgreSQL (tested on version 16; the group runs version 18). The full script `kampuskar_db.sql` was run from top to bottom on an
empty database with `psql -v ON_ERROR_STOP=1`. It finished with **0 errors**. The complete output is in
`full_script_output.txt`.

## Tests that must succeed (PART 12, tests 1-9)

| # | What is tested | Object(s) | Expected result | Actual result | Pass |
|---|---|---|---|---|---|
| 1 | A private taxi request from Main Gate to Congo Cross (6 km) gets its distance and fare automatically | `sp_request_ride`, `trg_ride_prepare`, `fn_estimate_fare` | 6.0 km, SLE 85.00 (25 + 10 x 6), status Requested | KK-00067, 6.0 km, SLE 85.00, Requested | Yes |
| 2 | The best available taxi driver is matched; the passenger receives an SMS with the driver's name, phone, rating and registration | `sp_match_driver`, `v_available_drivers`, `trg_ride_driver_check`, `trg_ride_sms`, `trg_ride_audit` | Highest-rated free taxi driver, status Accepted, SMS queued | Alusine Conteh (077210012, rating 4.67), AKT 213, Accepted; SMS text created | Yes |
| 3 | Starting and completing the ride divides the fare under the vehicle's supply model | `sp_update_ride_status`, `trg_ride_status_flow`, `trg_ride_earnings` | Independent: driver 95% = 80.75, KampusKar 5% = 4.25 | 80.75 / 0.00 / 4.25 | Yes |
| 4 | Rating a completed ride updates the driver's average | `trg_rating_check`, `trg_rating_average` | Average changes, count + 1 | 4.67 from 6 -> 4.71 from 7 | Yes |
| 5 | A payment equal to the passenger's share is accepted | `trg_payment_check` | INSERT 0 1 | INSERT 0 1 | Yes |
| 6 | A safety complaint puts the case under investigation and takes the driver offline; the coordinator then dismisses it | `trg_complaint_safety`, `sp_resolve_complaint` | Investigating, is_online = false | Investigating, f; then Dismissed | Yes |
| 7 | The administrator approves the pending driver; the approval is timed, audited and sent by SMS | `sp_decide_driver`, `trg_driver_approval` | Approved, approved_at set, audit row Pending -> Approved | Approved, t, DRIVER APPROVAL Pending -> Approved | Yes |
| 8 | Views and functions return correct figures | 8 views, `fn_campus_kpis`, `fn_driver_earnings`, `fn_estimate_fare` | Departure board shows shared rides; fares 51 / 85 / 124 for 6 km | 4 departures; 51.00 / 85.00 / 124.00 | Yes |
| 9 | Typed places: (a) from home in Calaba Town TO Limkokwing; (b) from the Car Park to a house address that is not saved, with the distance typed | `sp_request_ride`, `fn_place_key`, `fn_find_route`, `trg_ride_prepare` | (a) saved route found the other way round: 15 km kekeh = SLE 105.00; (b) 4.5 km taxi = SLE 70.00 | KK-00068 15.0 km SLE 105.00 (saved route); KK-00069 4.5 km SLE 70.00 | Yes |

## Tests that must be refused (tests 10-19)

These are commented out in the script so that it runs from top to bottom. Each was run on its own afterwards.

| # | What is tested | Rule | Error returned by PostgreSQL | Pass |
|---|---|---|---|---|
| 10 | A completed ride is set back to Requested | `trg_ride_status_flow` | Ride KK-00001 cannot change from Completed to Requested. | Yes |
| 11 | A suspended driver is given a ride | `trg_ride_driver_check` | Driver 14 is not approved to receive bookings (status: Suspended). | Yes |
| 12 | Three more passengers join a kekeh that already carries one (limit 3) | `trg_ride_capacity` | Ride KK-00061 has only 2 seat(s) left (limit 3). | Yes |
| 13 | A suspended driver goes online | `trg_driver_online` | Only an approved driver can go online. | Yes |
| 14 | A partnership vehicle is saved without an owner | CHECK on `vehicles` | new row for relation "vehicles" violates check constraint "vehicles_check" | Yes |
| 15 | A payment of SLE 1.00 for a SLE 123.00 share | `trg_payment_check` | The amount (SLE 1.00) does not match the passenger's fare share (SLE 123.00). | Yes |
| 16 | A phone number that is not 9 digits starting with 0 | CHECK on `users.phone` | new row for relation "users" violates check constraint "users_phone_check" | Yes |
| 17 | A weekly commission of SLE 11.40 is under-paid with SLE 1.00 | `sp_settle_commission` | SLE 1.00 is less than the SLE 11.40 owed for this week. | Yes |
| 18 | A trip to a typed place that is not saved, without a distance | `trg_ride_prepare` | KampusKar does not know the distance from Main Gate to Hill Cot Road. Please enter the approximate distance in km. | Yes |
| 19 | A map position outside Sierra Leone (London) is saved in PLACES | CHECK on `places.latitude` | new row for relation "places" violates check constraint "places_latitude_check" | Yes |

## Transactions (PART 11)

| Transaction | Expected | Actual |
|---|---|---|
| COMMIT: three students book the same shared taxi to Congo Cross (14:25, 14:30, 14:35, after afternoon classes) | One ride KK-00066 with 3 seats; SLE 85 / 3 = 28.33 each | KK-00066, 3 seats, share 28.33 |
| ROLLBACK: taxi rate mistakenly set to 100 per km | 625.00 inside the transaction, 85.00 after ROLLBACK | 625.00, then 85.00 |
| SAVEPOINT: keep the pickup description, undo a minimum fare of 0 | Description saved, kekeh minimum still 20.00 | Saved; 20.00 |

## Backup and restore

`backup/kampuskar_db_backup.sql` was made with `pg_dump --no-owner --no-privileges kampuskar_db` and restored into an
empty database without errors (69 rides and 15 triggers after restore). Running the twelve numbered files one after
another (`01_create_database.sql` to `12_tests.sql`, across the folders 2 to 6) also rebuilds the same database.

## SQL queries used by the application

`4_sql_queries/app_queries.sql` holds the 78 queries the PyQt6 application runs (as PREPARE statements) and lists the
8 stored-procedure calls. Running it after the full script returns no errors, which shows that every query the
application sends is valid against this database.
