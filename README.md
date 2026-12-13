# KampusKar Database (kampuskar_db)

**DCOMP 114 Database Systems - Final Group Project**

This is the PostgreSQL database behind **KampusKar**, a campus ride-hailing and transport management system for
university students, lecturers and staff in Sierra Leone. The same database is used by our PROG211 (OOP 1)
application, written in Python with PyQt6 (repository `kampuskar-app`).

> KampusKar connects passengers with approved drivers of kekehs, taxis and private cars. Passengers see the fare
> before they request, share "board and go" rides after classes, and receive the driver's details by SMS.
> Completed rides are divided between drivers, vehicle owners and KampusKar under three supply models.

## Submission checklist

| Requirement (DCOMP 114 brief) | Where it is in this repository |
|---|---|
| Physical model | `1_physical_model/kampuskar_erd.png` and `1_physical_model/data_dictionary.md` |
| PostgreSQL script for creating the database and tables | `kampuskar_db.sql` (the whole project in one script) and `2_create_database_and_tables/` |
| Sample data | `3_sample_data/03_sample_data.sql` |
| SQL queries used in the project | `4_sql_queries/`: updates, multi-table joins and aggregates, and `app_queries.sql` (the queries the OOP 1 application runs) |
| Views, indexes, stored procedures, triggers | `5_views_indexes_procedures_triggers/` |
| Database testing results | `6_testing/` (tests, results and screenshots of every test) and `screenshots/` |
| README explaining the database, setup, main features and how it supports the OOP 1 application | this file |

## Team

**Class:** BSEM1101, Semester 3 | **Group:** 8

| Name | Student ID | Role |
|---|---|---|
| Amadu Borboh Bah | 905005866 | application (PyQt6) and database integration |
| John M.A Koroma | 90500____ | Database design: physical model, tables and normalisation |
| Mohamed Alpha Dumbuya | 90500____ | Functions, triggers and stored procedures |
| Zainab M. Jalloh | 90500____ | Testing: test cases, screenshots and test results |
| Princess S. Turay | 90500____ | Documentation: README, data dictionary and report |

**Lecturer:** Sheik Umar Kanu (Database Systems)  
Limkokwing University of Creative Technology, Sierra Leone

## Main features

| Feature in the KampusKar report | Where it is in the database |
|---|---|
| Passengers register with a phone number | `users` (phone must be 9 digits starting with 0, unique) + `passengers` |
| Four roles: passenger, driver, campus coordinator, administrator | `users.role`; procedures check the role (e.g. only an Admin approves drivers) |
| Drivers apply from the app's sign-in screen; every new driver starts as *Pending* | `drivers.approval_status` (default `Pending`) |
| Drivers and vehicles approved before receiving bookings | `drivers.approval_status`, `vehicles.approval_status`, `sp_decide_driver`, `sp_decide_vehicle`, `trg_ride_driver_check`, `trg_driver_online` |
| Roadworthiness and insurance checked | `trg_vehicle_documents`, `v_available_drivers` |
| Pickup points, standby points, destinations, distances | `campuses`, `pickup_points`, `zones`, `routes` |
| Passengers type any pickup and drop-off place (e.g. from home in Calaba Town to Limkokwing, or from the Car Park to a house address); saved routes are found in either direction, otherwise the distance is typed | `rides.pickup_location`, `rides.dropoff_location`, `fn_place_key`, `fn_find_route`, `trg_ride_prepare` |
| Distance of any typed address measured on the map (OpenStreetMap), with positions saved for next time | `places` (positions inside Sierra Leone only); the app's MapService |
| Fare estimate (base fare + rate per km, minimum fare) | `vehicle_types`, `fn_estimate_fare`, `trg_ride_prepare` |
| Driver matching (approved, online, free, same campus, right vehicle, best rating) | `v_available_drivers`, `sp_match_driver` |
| Ride stages Requested -> Accepted -> In Progress -> Completed / Cancelled | `rides.status`, `trg_ride_status_flow`, `sp_update_ride_status` |
| Driver name, phone, registration and rating shown before boarding; SMS fallback | `v_ride_details`, `trg_ride_sms`, `sms_outbox` |
| Shared "board and go" rides after morning, afternoon, evening and night classes | `sp_request_ride` (groups passengers going the same way), `fn_departure_slot`, `v_departure_board` |
| Capacity limits and fare divided between passengers (SLE 85 / 3 = 28.33) | `trg_ride_capacity`, `trg_ride_shares`, `fn_recalculate_shares` |
| Three supply models: Independent 95/5, Partnership 25 owner / 75 KampusKar, Company 100% | `revenue_models`, `ride_earnings`, `trg_ride_earnings`, `v_revenue_by_model` |
| Weekly commission settlement by mobile money | `commission_settlements`, `sp_generate_weekly_settlements`, `sp_settle_commission`, `v_commission_owed` |
| Running costs and monthly profit of partnership and company vehicles | `vehicle_expenses`, `v_vehicle_monthly_profit` |
| Ratings and complaints; serious complaints lead to investigation or suspension | `ratings`, `complaints`, `trg_rating_average`, `trg_complaint_safety`, `sp_resolve_complaint` |
| Pilot evaluation: waiting time, completion, ratings, complaints, income | `fn_campus_kpis`, `v_driver_performance`, `fn_driver_earnings` |
| Every campus served: Limkokwing (the pilot), FBC, IPAM, COMAHS, MMTU, Bo, Kenema, Makeni; a student can book from any campus | `campuses`, `pickup_points` (each campus gate), `routes`; `launch_phase` keeps the roll-out order |
| Shared departures after classes at 11:30, 14:30, 17:30 and 20:30 | `fn_departure_slot`, `v_departure_board` |
| Protected passwords, change history, backups | `users.password_hash` (SHA-256, never the plain password), `audit_log`, `backup/` |

## Database objects

| Object | Count | Names |
|---|---|---|
| Tables | 23 | see `1_physical_model/data_dictionary.md` |
| Views | 8 | v_ride_details, v_available_drivers, v_departure_board, v_commission_owed, v_driver_performance, v_vehicle_monthly_profit, v_revenue_by_model, v_pending_approvals |
| Functions | 8 | fn_estimate_fare, fn_place_key, fn_find_route, fn_departure_slot, fn_seats_booked, fn_recalculate_shares, fn_driver_earnings, fn_campus_kpis |
| Triggers | 15 | trg_ride_prepare, trg_ride_status_flow, trg_ride_driver_check, trg_ride_earnings, trg_ride_sms, trg_ride_audit, trg_ride_capacity, trg_ride_shares, trg_rating_check, trg_rating_average, trg_complaint_safety, trg_driver_approval, trg_driver_online, trg_vehicle_documents, trg_payment_check |
| Stored procedures | 8 | sp_request_ride, sp_match_driver, sp_update_ride_status, sp_decide_driver, sp_decide_vehicle, sp_generate_weekly_settlements, sp_settle_commission, sp_resolve_complaint |
| Extra indexes | 11 | 9 search indexes (one partial) + 2 partial unique indexes (one current vehicle per driver, one current driver per vehicle) |

## Sample data

All 8 campuses are served: Limkokwing (the pilot campus), FBC, IPAM, COMAHS, MMTU, Njala Bo, ETU Kenema and
UNIMAK Makeni. Each campus has a Main Gate pickup point, and Limkokwing also has its Car Park. There are 33
destination zones (for example Lumley, Allen Town, Hamilton, Dwazark and Calaba Town) and 59 routes with distances.
The sample data has 49 users (an administrator, coordinators, 25 drivers and 21 passengers), 26 vehicles under the
three supply models, and 59 rides from 2 November to 3 December 2026, plus a few live rides that are timed from the
moment the script runs, so the departure board always shows upcoming rides. The names and phone numbers are made up.

Demo logins for the application: administrator `076100001` / `Admin@123`, coordinator `076100002` / `Coord@123`,
driver `077210012` / `Driver@123`, passenger `078300101` / `Pass@123`. Passwords are stored only as SHA-256 hashes.

## Physical model

![Physical model of kampuskar_db](1_physical_model/kampuskar_erd.png)

The physical model shows all 23 tables with their columns, primary keys and foreign keys, and the relationships
between them. Every column, its data type and its rules are listed in `1_physical_model/data_dictionary.md`.

## Normalisation (3NF)

- Every table has a single-subject primary key, and every non-key column depends on the whole key and nothing else.
- `users` is a **supertype**; `passengers` and `drivers` are subtypes that share its primary key. This matches the
  `Person -> Passenger / Driver` inheritance in the Python classes.
- Ratings and complaints do **not** store the driver: the driver is reached through the ride, so it can never disagree.
- `rides.distance_km` and `rides.estimated_fare` are kept on purpose as a **historical snapshot**: rates change with
  fuel prices and a fare already quoted to a passenger must not change afterwards.
- The departure period (Morning, Afternoon...) is not stored; `fn_departure_slot` works it out from the time.
- `rides.pickup_location` and `rides.dropoff_location` hold the places exactly as the passenger typed them, like the
  address on a parcel. When they match a saved pickup point and route, the ride also links to them (`pickup_point_id`,
  `route_id`), so the saved distance is used; when they don't (a house address), the passenger gives the distance.

## Setup

You need PostgreSQL 14 or newer. We used PostgreSQL 18 with pgAdmin 4.

**Option 1: pgAdmin 4 (recommended)**
1. In pgAdmin, click the `postgres` database, open *Tools > Query Tool*, open
   `2_create_database_and_tables/01_create_database.sql` and press **F5**. This creates `kampuskar_db`.
   (Or right-click *Databases > Create > Database...* and name it `kampuskar_db`.)
2. Click `kampuskar_db`, then *Tools > Query Tool*.
3. Open `kampuskar_db.sql` with the folder icon and press **F5**. It builds everything in order: tables, sample
   data, queries, functions, triggers, views, indexes, procedures, transactions and tests.

**Option 2: psql (command line)**
```bash
createdb -U postgres kampuskar_db
psql -U postgres -d kampuskar_db -v ON_ERROR_STOP=1 -f kampuskar_db.sql
```
If PostgreSQL does not use the default port 5432, add `-p` and the port number (for example `-p 1024`).

**Option 3: one part at a time** - run the numbered files in number order. Run `01_create_database.sql` on the
`postgres` database, then run the rest on `kampuskar_db`:

| Order | File |
|---|---|
| 1 | `2_create_database_and_tables/01_create_database.sql` (on the `postgres` database) |
| 2 | `2_create_database_and_tables/02_tables.sql` |
| 3 | `3_sample_data/03_sample_data.sql` |
| 4, 5 | `4_sql_queries/04_updates.sql`, `05_joins.sql` |
| 6 to 11 | `5_views_indexes_procedures_triggers/06_functions.sql`, `07_triggers.sql`, `08_views.sql`, `09_indexes.sql`, `10_procedures.sql`, `11_transactions.sql` |
| 12 | `6_testing/12_tests.sql` |

`02_tables.sql` drops and recreates every table first, so running the script again always gives a clean database
(rides added since are removed).

**Option 4: restore our backup** - `backup/kampuskar_db_backup.sql` is a plain SQL backup of our database, made
with pgAdmin 4. Create an empty `kampuskar_db`, open the file in the Query Tool on it and press **F5**, or:
```bash
createdb -U postgres kampuskar_db
psql -U postgres -d kampuskar_db -f backup/kampuskar_db_backup.sql
```

## SQL queries used in the project

- `4_sql_queries/04_updates.sql` - UPDATE statements on the sample data: every driver's average rating worked out
  from the ratings, a suspended driver's account suspended too, a passenger's new phone number, a renewed insurance,
  and a complaint taken for investigation.
- `4_sql_queries/05_joins.sql` - join queries: an INNER JOIN of 8 tables (completed rides with campus, places,
  passenger, driver, rating, vehicle and fare), LEFT and RIGHT JOINs, GROUP BY with HAVING, and the `users` table
  joined twice (each driver and the administrator who approved them).
- `4_sql_queries/app_queries.sql` - every query the KampusKar application sends to the database, grouped by the
  Python class and method that runs it. They are written as `PREPARE` statements (PostgreSQL's form of a
  parameterised query, where `$1`, `$2` are the values the app fills in), so running the file checks that every
  query the application uses is valid, without changing any data.

## Views, indexes, stored procedures and triggers

All are in `5_views_indexes_procedures_triggers/`, one file per kind of object:

- `06_functions.sql` - fare estimate, typed places and routes, departure periods, seats booked, fare shares, driver
  earnings and campus KPIs.
- `07_triggers.sql` - the business rules that check every change, whether it comes from the app or from pgAdmin:
  ride stages, approved drivers only, vehicle documents, capacity, fare division, earnings split, SMS and audit log.
- `08_views.sql` - ready-made results the app reads: ride details, available drivers, departure board, commission
  owed, driver performance, vehicle profit, revenue by model and pending approvals.
- `09_indexes.sql` - search indexes, a partial index for the departure board, and two partial unique indexes (one
  current vehicle per driver, one current driver per vehicle).
- `10_procedures.sql` - the main actions: request a ride, match a driver, move a ride through its stages, approve
  drivers and vehicles, weekly settlements, record commission and resolve complaints.
- `11_transactions.sql` - COMMIT, ROLLBACK and SAVEPOINT examples.

## Testing

All tests passed. The details are in `6_testing/test_results.md`, and every test was run in pgAdmin 4 on our laptop
with a screenshot of the result (see the test evidence document in `6_testing/`).

- 9 tests that must succeed: booking with automatic fare, driver matching with SMS, fare division, rating, payment,
  safety complaint, driver approval, views and functions, and typed places.
- 10 tests that must be refused, each with a clear error from PostgreSQL: for example a completed ride set back to
  Requested, a suspended driver given a ride, a fourth passenger in a kekeh, and a phone number that is not 9 digits.
- Transactions (COMMIT, ROLLBACK, SAVEPOINT), the backup and restore, and the application queries in
  `app_queries.sql`.

## How the database supports the OOP 1 application

KampusKar's PROG211 application (repository `kampuskar-app`, written in Python with PyQt6) keeps no data of its own:
everything it shows and saves lives in `kampuskar_db`. The two projects were designed together.

**1. One connection, repository classes, parameterised SQL.** The class `DatabaseConnection` (psycopg2) opens one
connection and runs every change inside a transaction (COMMIT, or ROLLBACK on any error). Nine repository classes
hold all the SQL; the rest of the program never writes SQL. Values are always passed separately (`%s`), never pasted
into the SQL text, which prevents SQL injection.

| Repository class (app) | Tables it uses | Views, functions and procedures it calls |
|---|---|---|
| `UserRepository` | users, passengers, drivers, campuses | sign-in and registration |
| `DriverRepository` | users, drivers, driver_assignments, ride_earnings | `sp_decide_driver`, `fn_driver_earnings`, `v_driver_performance` |
| `VehicleRepository` | vehicles, vehicle_types, vehicle_owners, driver_assignments | `sp_decide_vehicle` |
| `CampusRepository` | campuses, pickup_points, zones, routes, vehicle_types, revenue_models | `fn_estimate_fare` |
| `RideRepository` | rides, ride_passengers, payments, ratings, complaints | `sp_request_ride`, `sp_match_driver`, `sp_update_ride_status`, `v_ride_details`, `v_departure_board` |
| `FeedbackRepository` | ratings, complaints | `sp_resolve_complaint` |
| `FinanceRepository` | ride_earnings, payments, commission_settlements, vehicle_expenses | `sp_generate_weekly_settlements`, `sp_settle_commission`, `v_commission_owed`, `v_revenue_by_model`, `v_vehicle_monthly_profit` |
| `ReportRepository` | rides, sms_outbox, audit_log | `fn_campus_kpis`, `fn_departure_slot`, `v_available_drivers`, `v_pending_approvals` |
| `PlaceRepository` | places | places found on the map (OpenStreetMap), saved for next time |

**2. The classes match the tables.** Rows are turned into objects, and objects are saved back as rows:

| Python classes | Tables |
|---|---|
| `Person` (abstract) with `Passenger`, `Driver`, `Coordinator`, `Administrator` | `users` (supertype, with `role`) and the subtypes `passengers` and `drivers`, which share its primary key |
| `Vehicle` (abstract) with `Kekeh`, `Taxi`, `PrivateCar` | `vehicles` and `vehicle_types` (base fare, rate per km, minimum fare, seats) |
| `RevenueModel` with `IndependentDriverModel`, `OwnerPartnershipModel`, `CompanyFleetModel` | `revenue_models` and `ride_earnings` (95/5, 25/75, 100%) |
| `Ride` (abstract) with `PrivateRide`, `SharedRide` | `rides` and `ride_passengers` |
| `Campus`, `PickupPoint` | `campuses`, `pickup_points`, `zones`, `routes` |
| `Rating`, `Complaint` | `ratings`, `complaints` |

**3. The important actions are stored procedures.** When a passenger presses *Request ride*, the app calls
`sp_request_ride`; the procedure finds the route and distance, joins an existing shared ride going the same way or
creates a new one, and the triggers work out the fare. *Accept*, *Start trip*, *Complete*, *Approve*, *Settle* and
*Close complaint* work the same way. The rules therefore live in one place, the database.

**4. The triggers protect the data even outside the app.** If someone edits a table in pgAdmin, the same rules
still apply: a pending or suspended driver cannot get a ride, a kekeh cannot take a fourth passenger, a completed
ride cannot go back to Requested, and the fare is always divided again when someone joins or leaves a shared ride.

**5. The views feed the pages.** The *Today* page and the *Departures* page read `v_departure_board`; ride lists
read `v_ride_details`; driver matching reads `v_available_drivers`; the *Money* and *Reports* pages read the
commission, profit, revenue and KPI views and functions.

**6. SMS and history.** Triggers write the driver's details and every change of status to `sms_outbox` and
`audit_log`, which the app shows under *Reports* and *My trips*.

## Repository structure

```
kampuskar-database/
├── README.md                               this file
├── kampuskar_db.sql                        the whole database in one script
├── 1_physical_model/
│   ├── kampuskar_erd.png                   physical model (ERD)
│   └── data_dictionary.md                  every table and column
├── 2_create_database_and_tables/
│   ├── 01_create_database.sql
│   └── 02_tables.sql
├── 3_sample_data/
│   └── 03_sample_data.sql
├── 4_sql_queries/
│   ├── 04_updates.sql
│   ├── 05_joins.sql
│   └── app_queries.sql                     the queries the OOP 1 application runs
├── 5_views_indexes_procedures_triggers/
│   ├── 06_functions.sql
│   ├── 07_triggers.sql
│   ├── 08_views.sql
│   ├── 09_indexes.sql
│   ├── 10_procedures.sql
│   └── 11_transactions.sql
├── 6_testing/
│   ├── 12_tests.sql
│   ├── test_results.md
│   └── test evidence document              screenshots of every test
├── backup/
│   └── kampuskar_db_backup.sql             backup made with pgAdmin 4
└── screenshots/                            pgAdmin screenshots (below)
```

## Screenshots (pgAdmin 4)

**The 23 tables of kampuskar_db**

![Tables in pgAdmin](screenshots/00_pgadmin_tables.png)

**The list of tables**

![List of tables](screenshots/01_tables.png)

**Columns of the rides table**

![Rides table structure](screenshots/02_rides_structure.png)

**Views, functions and stored procedures**

![Views, functions and procedures](screenshots/03_views_functions_procedures.png)

**Triggers**

![Triggers](screenshots/04_triggers.png)

**Join of 8 tables: completed rides**

![Join query](screenshots/05_join_query.png)

**Departure board view**

![Departure board](screenshots/06_view_departure_board.png)

**Available drivers and the fare function**

![Available drivers and fare function](screenshots/07_function_and_matching.png)

**A shared ride's fare divided between passengers**

![Shared fare division](screenshots/08_shared_fare_division.png)

**Revenue by supply model**

![Revenue by model](screenshots/09_revenue_by_model.png)

**Transaction rolled back (the taxi fare stays SLE 85.00)**

![Rollback](screenshots/10_transaction_rollback.png)

**A trigger refusing bad data**

![Rule refusing bad data](screenshots/11_rules_refusing_bad_data.png)

**Indexes**

![Indexes](screenshots/12_indexes.png)

**Audit log and SMS messages created by the triggers**

![Audit log and SMS](screenshots/13_audit_and_sms.png)

**Campus KPIs for the Limkokwing pilot (November 2026)**

![Campus KPIs](screenshots/14_kpis_commission.png)

**Every campus and its pickup points**

![Campuses and pickup points](screenshots/15_campuses_pickup_points.png)

**Typed pickup and drop-off places**

![Typed places](screenshots/16_typed_places.png)

## Tools used

PostgreSQL 18, pgAdmin 4, Visual Studio Code and GitHub. We used Claude, an AI assistant, to help draft parts of
the SQL scripts and this documentation. Our group reviewed, ran and tested everything on our own computers, and we
can explain every part of the database.

## Digital Public Good alignment

Open licence (MIT), open technology (PostgreSQL), no personal data beyond what a ride needs (passwords stored only
as hashes), documented and reproducible from one script, and aimed at SDG 9 (resilient infrastructure), SDG 11
(sustainable cities and transport) and SDG 4 (getting students to class safely).

## Licence

MIT - see `LICENSE`.
