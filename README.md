# Digital Engagement Metrics 
This repository contains a **Oracle-SQL script** that builds a consolidated `RESULTS` table of **weekly and monthly digital KPIs** for a retail-banking–style environment. The focus is on demonstrating metric design, data shaping, and cohort logic—**without exposing proprietary systems, credentials, or customer data**.

## Overview

The script models an end-to-end KPI pipeline that:

- Defines rolling **time windows** (last week, last 30/60/90 days, prior month, “week 90 days ago,” etc.).
- Curates **base populations** (open product holders, product-active customers, digitally registered/active users).
- Calculates **engagement and servicing KPIs**, including:
  - New registrations (web & mobile), unique vs. total logins, device diversity.
  - Paperless adoption and contact-detail coverage (valid email/mobile).
  - Product activity (e.g., recent credit-card transactions).
  - Journey events (e.g., debit-card payment started/completed).
  - Security and profile updates (password reset, username change, address/email/phone updates, biometrics events).
  - NTB/ETB-style segmentation and **dormancy** views.
- Normalizes outputs into a single, dashboard-friendly table:  
  `RESULTS (Metric, Figures, Report_Frequency)`.

## What’s Included

- **`Digital_Engagement_metrics.sql`** — end-to-end logic:
  - Temporary/base tables for product and channel activity
  - Weekly & monthly KPI inserts into `RESULTS`
  - Clean-up of interim objects
  - Oracle date logic (`SYSDATE`, `NEXT_DAY`, `ADD_MONTHS`, `TRUNC`) and set operations (`UNION`, `MINUS`) for clear, auditable transformations

## Design Highlights

- **Separation of concerns:** base populations → activity windows → KPI assembly → final `RESULTS`.
- **Cohortable outputs:** consistent `Metric` labels for plug-and-play use in BI dashboards or notebook analysis.
- **Auditable logic:** explicit interim tables to make each metric’s lineage easy to review or adapt.
- **Vendor-neutral framing:** while Oracle syntax is used, the patterns map cleanly to other SQL dialects with minor date/function changes.
