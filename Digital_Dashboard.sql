-- Notes:
-- * UNC path redacted.
-- * Logic preserved; identifiers renamed for portfolio use.

-- --------------------------
-- Runtime variables (SQL*Plus style)
-- --------------------------

var v_week_start_dt            VARCHAR2(20)
exec :v_week_start_dt := NEXT_DAY(SYSDATE,'SUNDAY')-14

var v_week_end_dt              VARCHAR2(20)
exec :v_week_end_dt := NEXT_DAY(SYSDATE,'SATURDAY')-7

var v_month_start_dt           VARCHAR2(20)
exec :v_month_start_dt := ADD_MONTHS(TRUNC(SYSDATE, 'MONTH'),-1)

var v_month_end_dt             VARCHAR2(20)
exec :v_month_end_dt := TRUNC(SYSDATE, 'MONTH')-1

var v_week_start_monthno       NUMBER
exec :v_week_start_monthno := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)

var v_week_end_monthno         NUMBER
exec :v_week_end_monthno := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-7)

var v_wk_start_minus90         VARCHAR2(20)
exec :v_wk_start_minus90 := NEXT_DAY(SYSDATE,'SUNDAY')-105

-- \\corp.example.local\Shared\path\redacted  (redacted original UNC path)

var v_wk_end_minus90           VARCHAR2(20)
exec :v_wk_end_minus90 := NEXT_DAY(SYSDATE,'SATURDAY')-98

var v_dt_minus_90              VARCHAR2(20)
exec :v_dt_minus_90 := NEXT_DAY(SYSDATE,'SATURDAY')-97

var v_dt_minus_30              VARCHAR2(20)
exec :v_dt_minus_30 := NEXT_DAY(SYSDATE,'SATURDAY')-37

var v_two_months_ago_start     VARCHAR2(20)
exec :v_two_months_ago_start := ADD_MONTHS(TRUNC(SYSDATE, 'MONTH'),-3)

var v_two_months_ago_end       VARCHAR2(20)
exec :v_two_months_ago_end := ADD_MONTHS(TRUNC(SYSDATE, 'MONTH'),-2)-1


/*==========================
  KPI result bucket
==========================*/

DROP TABLE kpi_results PURGE;

CREATE TABLE kpi_results (
  kpi_name   VARCHAR2(255),
  kpi_value  NUMBER,
  kpi_freq   VARCHAR2(100)
);


/*==========================
  Open products (cards / saver)
==========================*/

DROP TABLE stg_cards_open PURGE;

CREATE TABLE stg_cards_open AS
SELECT  a.CLIENTID,
        a.CC_ACCOUNT_NUMBER,
        a.CC_STATUS,
        a.CC_STMT_FLAG,
        a.CC_DATE_OPENED,
        b.CA_SOURCE_CODE
FROM    SRCBANK.STG_CREDIT_CARD a
LEFT JOIN SRCBANK.STG_APPLICATION b
       ON SUBSTR(a.CC_ACCOUNT_NUMBER, 7, 10) = b.CA_DISPLAY_ACCOUNT_NUMBER
WHERE   a.CC_STATUS NOT IN ('8','9','Z')
AND     a.CC_DATE_CLOSED IS NULL;


DROP TABLE stg_card_txn_12m PURGE;

CREATE TABLE stg_card_txn_12m AS
SELECT  DISTINCT CC_ACCOUNT_NUMBER
FROM    SRCBANK.STG_CREDIT_CARD_TRANSACTION t
WHERE   t.CC_LOAD_DATE >  ADD_MONTHS(NEXT_DAY(SYSDATE,'SATURDAY')-7, -12)
AND     t.CC_LOAD_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7
AND     t.CC_BILLED_AMOUNT <> 0;


DROP TABLE base_cards_open_txn_12m PURGE;

CREATE TABLE base_cards_open_txn_12m AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ DISTINCT a.CLIENTID
FROM    stg_cards_open a
JOIN    stg_card_txn_12m b
  ON    a.CC_ACCOUNT_NUMBER = b.CC_ACCOUNT_NUMBER;

DROP TABLE stg_card_txn_12m PURGE;


DROP TABLE stg_saver_open PURGE;

CREATE TABLE stg_saver_open AS
SELECT  CLIENTID_1 AS CLIENTID,
        ES_DATE_OPENED,
        ES_ACCOUNT_NUMBER
FROM    SRCBANK.STG_EVERYDAY_SAVER
WHERE   ES_STATUS <> '8'
AND     ES_DATE_CLOSED IS NULL
UNION
SELECT  CLIENTID_2 AS CLIENTID,
        ES_DATE_OPENED,
        ES_ACCOUNT_NUMBER
FROM    SRCBANK.STG_EVERYDAY_SAVER
WHERE   ES_STATUS <> '8'
AND     ES_DATE_CLOSED IS NULL;


DROP TABLE base_open_cards_or_saver PURGE;

CREATE TABLE base_open_cards_or_saver AS
SELECT  CLIENTID, CC_DATE_OPENED AS DATE_OPENED, CC_ACCOUNT_NUMBER AS ACCOUNT_NUMBER
FROM    stg_cards_open
UNION
SELECT  CLIENTID, ES_DATE_OPENED AS DATE_OPENED, ES_ACCOUNT_NUMBER AS ACCOUNT_NUMBER
FROM    stg_saver_open;


/*==========================
  First Mobile/Web logons
==========================*/

DROP TABLE stg_first_mobile_login PURGE;

CREATE TABLE stg_first_mobile_login AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */
        a.CLIENTID,
        a.MIB_FIRST_LOGON_DATE AS FIRST_LOGIN
FROM    SRCBANK.STG_MIB_LOGON a
JOIN    base_open_cards_or_saver b
  ON    a.CLIENTID = b.CLIENTID;


INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT  COUNT(DISTINCT CLIENTID),
        'New Mobile First-Logins (wk)',
        'Weekly'
FROM    stg_first_mobile_login
WHERE   FIRST_LOGIN >= :v_week_start_dt
AND     FIRST_LOGIN <= :v_week_end_dt;

COMMIT;


INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT  COUNT(DISTINCT a.CLIENTID),
        'New Mobile First-Logins – New-to-Product (wk)',
        'Weekly'
FROM    stg_first_mobile_login a
JOIN    base_open_cards_or_saver b
  ON    a.CLIENTID = b.CLIENTID
WHERE   a.FIRST_LOGIN >= :v_week_start_dt
AND     a.FIRST_LOGIN <= :v_week_end_dt
AND     b.DATE_OPENED >= :v_dt_minus_90;

COMMIT;


INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT  COUNT(DISTINCT z.CLIENTID),
        'New Mobile First-Logins – Existing (wk)',
        'Weekly'
FROM    (
          SELECT CLIENTID
          FROM   stg_first_mobile_login
          WHERE  FIRST_LOGIN >= :v_week_start_dt
          AND    FIRST_LOGIN <= :v_week_end_dt
          MINUS
          SELECT a.CLIENTID
          FROM   stg_first_mobile_login a
          JOIN   base_open_cards_or_saver b
          ON     a.CLIENTID = b.CLIENTID
          WHERE  a.FIRST_LOGIN >= :v_week_start_dt
          AND    a.FIRST_LOGIN <= :v_week_end_dt
          AND    b.DATE_OPENED >= :v_dt_minus_90
        ) z;

COMMIT;


/*==========================
  Paperless flags & actives
==========================*/

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT  COUNT(DISTINCT a.CLIENTID),
        'Paperless Card Statements (wk)',
        'Weekly'
FROM    stg_cards_open a
WHERE   a.CC_STMT_FLAG IS NOT NULL;

COMMIT;


INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT  COUNT(CLIENTID),
        'Active Cardholders – 12m (wk)',
        'Weekly'
FROM    base_cards_open_txn_12m;

COMMIT;


DROP TABLE stg_has_mobile PURGE;

CREATE TABLE stg_has_mobile AS
SELECT  DISTINCT a.CLIENTID
FROM    SRCBANK.STG_CUSTOMER_ADDRESS a
WHERE   a.MOBILETEL IS NOT NULL
    OR  a.HOMETEL LIKE '07%';


DROP TABLE stg_has_email PURGE;

CREATE TABLE stg_has_email AS
SELECT  DISTINCT a.CLIENTID
FROM    SRCBANK.STG_CUSTOMER_ADDRESS a
WHERE   a.EMAIL IS NOT NULL
AND     a.EMAIL LIKE '%_@__%.__%'
AND     LOWER(a.EMAIL) <> 'no.email@address.com';


DROP TABLE stg_has_any_contact PURGE;

CREATE TABLE stg_has_any_contact AS
SELECT  DISTINCT CLIENTID FROM stg_has_email
UNION
SELECT  DISTINCT CLIENTID FROM stg_has_mobile;


DECLARE
  is_new_month BOOLEAN;
BEGIN
  is_new_month := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) >
                  EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)
                  OR (EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) = 1
                  AND EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14) = 12);

  IF is_new_month THEN
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT CLIENTID),
           'Active Cardholders 12m – Missing Valid Email (mo)',
           'Monthly'
    FROM   (SELECT DISTINCT CLIENTID FROM base_cards_open_txn_12m
            MINUS
            SELECT DISTINCT CLIENTID FROM stg_has_email);
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT CLIENTID),
           'Active Cardholders 12m – Missing Mobile (mo)',
           'Monthly'
    FROM   (SELECT DISTINCT CLIENTID FROM base_cards_open_txn_12m
            MINUS
            SELECT DISTINCT CLIENTID FROM stg_has_mobile);
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT CLIENTID),
           'Active Cardholders 12m – Missing Mobile & Email (mo)',
           'Monthly'
    FROM   (SELECT DISTINCT CLIENTID FROM base_cards_open_txn_12m
            MINUS
            SELECT DISTINCT CLIENTID FROM stg_has_any_contact);
    COMMIT;

    -- Monthly DIVA counts (labels rephrased)
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(*) AS kpi_value,
           CASE
             WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_REGISTRATION_SUCCESSFUL' THEN 'DIVA – Registration Success (mo)'
             WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_REGISTRATION_PENDING'    THEN 'DIVA – Registration Pending (mo)'
             WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_FAILED_BATCH'             THEN 'DIVA – Post-Checks Failed (mo)'
             WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_PASSED_BATCH'             THEN 'DIVA – Post-Checks Passed (mo)'
             ELSE 'DIVA – Other (mo)'
           END AS kpi_name,
           'Monthly' AS kpi_freq
    FROM   SRCBANK.STG_ECOMMERCE_CAM a
    WHERE  a.EC_ACTION_NAME IN (
             'DIVA_REGISTRATION_SUCCESSFUL',
             'DIVA_REGISTRATION_PENDING',
             'DIVAPENDINGREGISTRATIONPROVISIONING',
             'DIVA_PASSED_BATCH',
             'DIVA_FAILED_BATCH'
           )
    AND    a.EC_ACTION_DATE >= :v_month_start_dt
    AND    a.EC_ACTION_DATE <= :v_month_end_dt
    AND    a.EC_LOAD_BUSINESS_DATE > DATE '2025-03-01'
    GROUP BY
           CASE
             WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_REGISTRATION_SUCCESSFUL' THEN 'DIVA – Registration Success (mo)'
             WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_REGISTRATION_PENDING'    THEN 'DIVA – Registration Pending (mo)'
             WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_FAILED_BATCH'             THEN 'DIVA – Post-Checks Failed (mo)'
             WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_PASSED_BATCH'             THEN 'DIVA – Post-Checks Passed (mo)'
             ELSE 'DIVA – Other (mo)'
           END;
    COMMIT;
  END IF;
END;
/

COMMIT;


-- Weekly DIVA
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(*) AS kpi_value,
       CASE
         WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_REGISTRATION_SUCCESSFUL' THEN 'DIVA – Registration Success (wk)'
         WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_REGISTRATION_PENDING'    THEN 'DIVA – Registration Pending (wk)'
         WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_FAILED_BATCH'             THEN 'DIVA – Post-Checks Failed (wk)'
         WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_PASSED_BATCH'             THEN 'DIVA – Post-Checks Passed (wk)'
         ELSE 'DIVA – Other (wk)'
       END AS kpi_name,
       'Weekly' AS kpi_freq
FROM   SRCBANK.STG_ECOMMERCE_CAM a
WHERE  a.EC_ACTION_NAME IN (
         'DIVA_REGISTRATION_SUCCESSFUL',
         'DIVA_REGISTRATION_PENDING',
         'DIVAPENDINGREGISTRATIONPROVISIONING',
         'DIVA_PASSED_BATCH',
         'DIVA_FAILED_BATCH'
       )
AND    a.EC_ACTION_DATE >= :v_week_start_dt
AND    a.EC_ACTION_DATE <= :v_week_end_dt
AND    a.EC_LOAD_BUSINESS_DATE > DATE '2025-03-01'
GROUP BY
       CASE
         WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_REGISTRATION_SUCCESSFUL' THEN 'DIVA – Registration Success (wk)'
         WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_REGISTRATION_PENDING'    THEN 'DIVA – Registration Pending (wk)'
         WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_FAILED_BATCH'             THEN 'DIVA – Post-Checks Failed (wk)'
         WHEN UPPER(a.EC_ACTION_NAME) = 'DIVA_PASSED_BATCH'             THEN 'DIVA – Post-Checks Passed (wk)'
         ELSE 'DIVA – Other (wk)'
       END;

COMMIT;


-- Active 12m paper vs paperless
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT  SUM(kpi_value), kpi_name, 'Weekly'
FROM   (
  SELECT COUNT(a.CLIENTID) AS kpi_value,
         CASE
           WHEN a.CC_STMT_FLAG IS NOT NULL THEN 'Active Cardholders 12m – Paperless'
           ELSE 'Active Cardholders 12m – Paper'
         END AS kpi_name
  FROM   stg_cards_open a
  WHERE  a.CLIENTID IN (SELECT CLIENTID FROM base_cards_open_txn_12m)
  GROUP  BY a.CC_STMT_FLAG
)
GROUP BY kpi_name;

COMMIT;


-- Paperless saver
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ COUNT(DISTINCT a.CLIENTID),
        'Paperless Savings Statements (wk)',
        'Weekly'
FROM    stg_saver_open a
JOIN    SRCBANK.STG_CUSTOMER b
  ON    a.CLIENTID = b.CLIENTID
WHERE   b.DELIVERY_PREFERENCE_CODE NOT IN ('1','2');

COMMIT;


-- Active cardholders + saver-only
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT  COUNT(DISTINCT CLIENTID),
        'Active Cardholders (12m) + Saver-Only (wk)',
        'Weekly'
FROM   (
  SELECT CLIENTID FROM base_cards_open_txn_12m
  UNION
  SELECT b.CLIENTID
  FROM   stg_saver_open b
  WHERE  b.CLIENTID NOT IN (SELECT c.CLIENTID FROM stg_cards_open c)
);

COMMIT;


DROP TABLE stg_saver_open PURGE;


-- Monthly first mobile logins
DECLARE
  is_new_month BOOLEAN;
BEGIN
  is_new_month := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) >
                  EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)
                  OR (EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) = 1
                  AND EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14) = 12);
  IF is_new_month THEN
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT CLIENTID),
           'New Mobile First-Logins (mo)',
           'Monthly'
    FROM   stg_first_mobile_login
    WHERE  FIRST_LOGIN >= :v_month_start_dt
    AND    FIRST_LOGIN <= :v_month_end_dt;
    COMMIT;
  END IF;
END;
/

COMMIT;

DROP TABLE stg_first_mobile_login PURGE;


-- Cards opened two months ago & paperless now
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Cards Opened (T-2 months)',
       'Monthly'
FROM   stg_cards_open
WHERE  CC_DATE_OPENED >= :v_two_months_ago_start
AND    CC_DATE_OPENED <= :v_two_months_ago_end;

COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'T-2 Month Card Opens Now Paperless',
       'Monthly'
FROM   stg_cards_open
WHERE  CC_DATE_OPENED >= :v_two_months_ago_start
AND    CC_DATE_OPENED <= :v_two_months_ago_end
AND    CC_STMT_FLAG IS NOT NULL;

COMMIT;


/*==========================
  Registered bases
==========================*/

DROP TABLE base_mobile_registered PURGE;

CREATE TABLE base_mobile_registered AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ DISTINCT a.CLIENTID
FROM    base_open_cards_or_saver a
JOIN    SRCBANK.STG_MIB_LOGON b
  ON    a.CLIENTID = b.CLIENTID
WHERE   b.MIB_FIRST_LOGON_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7;


DROP TABLE base_web_registered PURGE;

CREATE TABLE base_web_registered AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ DISTINCT a.CLIENTID
FROM    base_open_cards_or_saver a
JOIN    SRCBANK.STG_PIB_LOGON b
  ON    a.CLIENTID = b.CLIENTID
WHERE   b.PIB_FIRST_LOGON_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7;


-- Customers acquired in the week T-90
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(CLIENTID),
       'Opens During Week T-90 (wk)',
       'Weekly'
FROM   base_open_cards_or_saver
WHERE  DATE_OPENED >= :v_wk_start_minus90
AND    DATE_OPENED <= :v_wk_end_minus90;

COMMIT;


-- Registered bases sizes
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Web Registered Base (<=7y)',
       'Weekly'
FROM   base_web_registered;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Mobile Registered Base (<=7y)',
       'Weekly'
FROM   base_mobile_registered;
COMMIT;


-- Digitally registered base (<=7y)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT d.CLIENTID),
       'Digitally Registered Base (<=7y)',
       'Weekly'
FROM  (
  SELECT DISTINCT a.CLIENTID FROM base_web_registered a
  FULL JOIN (
    SELECT CLIENTID
    FROM   SRCBANK.STG_MIB_LOGON
    WHERE  MIB_FIRST_LOGON_DATE >= ADD_MONTHS(NEXT_DAY(SYSDATE,'SATURDAY'), -12*7)
  ) c ON a.CLIENTID = c.CLIENTID
) d;

COMMIT;

DROP TABLE base_web_registered PURGE;
DROP TABLE base_mobile_registered PURGE;


/*==========================
  Recent activity windows
==========================*/

DROP TABLE fact_web_90d PURGE;

CREATE TABLE fact_web_90d AS
SELECT  DISTINCT CLIENTID, EC_ACTION_DATE, EC_ACTION, EC_SESSION_ID, EC_PAGE_NAME
FROM    SRCBANK.STG_ECOMMERCE_MIA
WHERE   EC_ACTION_DATE >= NEXT_DAY(SYSDATE,'SUNDAY')-97
AND     EC_ACTION_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7;


DROP TABLE fact_mobile_90d PURGE;

CREATE TABLE fact_mobile_90d AS
SELECT  DISTINCT CLIENTID, LOAD_BUSINESS_DATE, SESSION_CORRELATION,
        CASE WHEN CHANNEL_ID IN ('WEB','OHI') THEN 'PIB' ELSE 'MIB' END AS CHANNEL_ID
FROM    SRCBANK.STG_MOBILE_BANK_SERVICING
WHERE   LOAD_BUSINESS_DATE >= NEXT_DAY(SYSDATE,'SUNDAY')-98
AND     LOAD_BUSINESS_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7;


-- Product-active but mobile-dormant
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Product-Active, Mobile-Dormant (wk)',
       'Weekly'
FROM   base_cards_open_txn_12m a
WHERE  a.CLIENTID NOT IN (
  SELECT CLIENTID FROM fact_mobile_90d WHERE CHANNEL_ID = 'MIB'
);
COMMIT;


-- Mobile-active but not product-active
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Mobile-Active 90d, Not Product-Active (wk)',
       'Weekly'
FROM   fact_mobile_90d a
WHERE  a.CHANNEL_ID = 'MIB'
AND    a.CLIENTID NOT IN (SELECT CLIENTID FROM base_cards_open_txn_12m);
COMMIT;

DROP TABLE base_cards_open_txn_12m PURGE;


-- Selected PIB actions (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(kpi_name), kpi_name, 'Weekly'
FROM (
  SELECT EC_ACTION,
         CASE
           WHEN EC_ACTION = 'CLI_ELIG' THEN 'Web – Credit Limit Increase Requests (wk)'
           ELSE 'Web – Other Action (wk)'
         END AS kpi_name
  FROM   fact_web_90d
  WHERE  EC_ACTION_DATE >= :v_week_start_dt
  AND    EC_ACTION_DATE <= :v_week_end_dt
) t
GROUP BY kpi_name;

COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(EC_ACTION),
       'Web – Credit Limit Increase Requests (wk)',
       'Weekly'
FROM   fact_web_90d
WHERE  EC_ACTION_DATE >= :v_week_start_dt
AND    EC_ACTION_DATE <= :v_week_end_dt
AND    EC_ACTION IN ('CLI_ELIG','CLI_REFER','CLI_NOT_ELIG');

COMMIT;


-- Web security & statement view actions (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(clientid), kpi_name, 'Weekly'
FROM (
  SELECT DISTINCT clientid, EC_ACTION,
         CASE
           WHEN EC_ACTION = 'PASSWORD_CHANGE_START'  THEN 'Web – Password Change: Start (wk)'
           WHEN EC_ACTION = 'PASSWORD_CHANGE_SUC'    THEN 'Web – Password Change: Success (wk)'
           WHEN EC_ACTION = 'PASSWORD_RESET_START'   THEN 'Web – Password Reset: Start (wk)'
           WHEN EC_ACTION = 'PASSWORD_RESET_SUC'     THEN 'Web – Password Reset: Success (wk)'
           WHEN EC_ACTION = 'SEC_OFR_RESET_FINISH'   THEN 'Web – Offline Security Reset: Call Us (wk)'
           WHEN EC_ACTION = 'SEC_USERNAME_CHANGE_SUC' THEN 'Web – Username Change: Success (wk)'
           WHEN EC_ACTION = 'YS_DSP'                 THEN 'Web – Statement View (wk)'
           WHEN EC_ACTION = 'EMAIL_UPDATE_STARTED'   THEN 'Web – Email Update Started (wk)'
           ELSE 'Web – Other Action (wk)'
         END AS kpi_name
  FROM   fact_web_90d
  WHERE  EC_ACTION_DATE >= :v_week_start_dt
  AND    EC_ACTION_DATE <= :v_week_end_dt
)
GROUP BY kpi_name
ORDER BY COUNT(clientid);

COMMIT;


-- Direct debit started/completed (weekly; WEB/OHI)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(CLIENTID), kpi_name, 'Weekly'
FROM (
  SELECT DISTINCT CLIENTID, EVENT_ID,
         CASE
           WHEN EVENT_ID = 'DIRECT_DEBIT_CREATE_CONFIRM' THEN 'Direct Debit Setup Completed (wk)'
           WHEN EVENT_ID = 'DIRECT_DEBIT_DETAILS'        THEN 'Direct Debit Setup Started (wk)'
           ELSE 'Other Action (wk)'
         END AS kpi_name
  FROM   SRCBANK.STG_MOBILE_BANK_SERVICING
  WHERE  LOAD_BUSINESS_DATE >= :v_week_start_dt
  AND    LOAD_BUSINESS_DATE <= :v_week_end_dt
  AND    CHANNEL_ID IN ('WEB','OHI')
)
GROUP BY kpi_name
ORDER BY COUNT(CLIENTID);

COMMIT;


-- Historic web CAM signals (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(CLID), kpi_name, 'Weekly'
FROM (
  SELECT DISTINCT CLID, ACTION_NAME,
         CASE
           WHEN ACTION_NAME = 'OFR'            THEN 'Web – Offline Security Reset: Call Us (wk)'
           WHEN ACTION_NAME = 'PSK PIN RESET'  THEN 'Web – Security Device PIN Reset (wk)'
           ELSE 'Web – Other Action (wk)'
         END AS kpi_name
  FROM   SRCREP.ECOMM_EVENTS
  WHERE  ACTION_DATE >= :v_week_start_dt
  AND    ACTION_DATE <= :v_week_end_dt
)
GROUP BY kpi_name;

COMMIT;


-- Mobile CAM signals (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(CLIENTID), kpi_name, 'Weekly'
FROM (
  SELECT DISTINCT CLIENTID, EC_DESCRIPTION,
         CASE
           WHEN EC_DESCRIPTION = 'MOB LOGIN PIN INCORRECT AND LOCKED'                           THEN 'Mobile – Login PIN Incorrect & Locked (wk)'
           WHEN EC_DESCRIPTION = 'BIOMETRICS ENABLED PIN ENTRY SUCCESSFUL'                      THEN 'Mobile – Biometrics Enabled, PIN Entry Success (wk)'
           WHEN EC_DESCRIPTION = 'BIOMETRICS FINGERPRINT ENABLED IN SETTINGS SUCCESSFUL'        THEN 'Mobile – Fingerprint Enabled (wk)'
           WHEN EC_DESCRIPTION = 'Face ID provided during log on is successfully verified'      THEN 'Mobile – Face ID Verified (wk)'
           WHEN EC_DESCRIPTION = 'Fingerprint provided during log on is successfully verified'  THEN 'Mobile – Fingerprint Verified (wk)'
           WHEN EC_DESCRIPTION = 'BIOMETRICS FACEIDENABLED IN SETTINGS SUCCESSFUL'              THEN 'Mobile – FaceID Enabled (wk)'
           WHEN EC_DESCRIPTION = 'RECOVER PIN SUCCESSFUL'                                       THEN 'Mobile – Recover PIN Successful (wk)'
           ELSE 'Mobile – Other Action (wk)'
         END AS kpi_name
  FROM   SRCBANK.STG_ECOMMERCE_CAM
  WHERE  EC_ACTION_DATE >= :v_week_start_dt
  AND    EC_ACTION_DATE <= :v_week_end_dt
)
GROUP BY kpi_name;

COMMIT;


-- Monthly web actions (CLI etc.)
DECLARE
  is_new_month BOOLEAN;
BEGIN
  is_new_month := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) >
                  EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)
                  OR (EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) = 1
                  AND EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14) = 12);
  IF is_new_month THEN
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(kpi_name), kpi_name, 'Monthly'
    FROM (
      SELECT EC_ACTION,
             CASE WHEN EC_ACTION = 'CLI_ELIG'
                  THEN 'Web – Credit Limit Increase Requests (mo)'
                  ELSE 'Web – Other Action (mo)' END AS kpi_name
      FROM   fact_web_90d
      WHERE  EC_ACTION_DATE >= :v_month_start_dt
      AND    EC_ACTION_DATE <= :v_month_end_dt
    )
    GROUP BY kpi_name;
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(EC_ACTION),
           'Web – Credit Limit Increase Requests (mo)',
           'Monthly'
    FROM   fact_web_90d
    WHERE  EC_ACTION_DATE >= :v_month_start_dt
    AND    EC_ACTION_DATE <= :v_month_end_dt
    AND    EC_ACTION IN ('CLI_ELIG','CLI_REFER','CLI_NOT_ELIG');
    COMMIT;

    -- Web/Mobile contact detail updates (mo)
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(kpi_name), kpi_name, 'Monthly'
    FROM (
      SELECT a.EC_ACTION,
             CASE
               WHEN a.EC_ACTION IN ('EMAIL_UPDATED','REG_EMAIL_CREATE') THEN 'Web – Email Updates (mo)'
               WHEN a.EC_ACTION = 'TELE_UPDATED'                        THEN 'Web – Phone Updates (mo)'
               WHEN a.EC_ACTION = 'POST_UPDATED'                        THEN 'Web – Address Updates (mo)'
             END AS kpi_name
      FROM   fact_web_90d a
      WHERE  a.EC_ACTION_DATE >= :v_month_start_dt
      AND    a.EC_ACTION_DATE <= :v_month_end_dt

      UNION ALL

      SELECT b.EVENT_ID,
             CASE
               WHEN b.EVENT_ID IN ('UPDATE_CUSTOMER_WORK_TELEPHONE_NUMBERS','UPDATE_CUSTOMER_HOME_NUMBERS',
                                   'UPDATE_CUSTOMER_MOBILE_TELEPHONE_NUMBERS','DELETE_CUSTOMER_HOME_NUMBERS',
                                   'DELETE_CUSTOMER_WORK_TELEPHONE_NUMBERS') THEN 'Web – Phone Updates (mo)'
               WHEN b.EVENT_ID = 'UPDATE_CUSTOMER_HOME_ADDRESS'             THEN 'Web – Address Updates (mo)'
               WHEN b.EVENT_ID = 'UPDATE_CUSTOMER_EMAIL_ADDRESSES'          THEN 'Web – Email Updates (mo)'
             END AS kpi_name
      FROM   SRCBANK.STG_MOBILE_BANK_SERVICING b
      WHERE  b.CHANNEL_ID IN ('WEB','OHI')
      AND    b.LOAD_BUSINESS_DATE >= :v_month_start_dt
      AND    b.LOAD_BUSINESS_DATE <= :v_month_end_dt
    )
    GROUP BY kpi_name;
    COMMIT;

    -- Monthly web security bundle
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(clientid), kpi_name, 'Monthly'
    FROM (
      SELECT DISTINCT clientid, EC_ACTION,
             CASE
               WHEN EC_ACTION = 'PASSWORD_CHANGE_START' THEN 'Web – Password Change: Start (mo)'
               WHEN EC_ACTION = 'PASSWORD_CHANGE_SUC'   THEN 'Web – Password Change: Success (mo)'
               WHEN EC_ACTION = 'PASSWORD_RESET_START'  THEN 'Web – Password Reset: Start (mo)'
               WHEN EC_ACTION = 'PASSWORD_RESET_SUC'    THEN 'Web – Password Reset: Success (mo)'
               WHEN EC_ACTION = 'SEC_USERNAME_CHANGE_SUC' THEN 'Web – Username Change: Success (mo)'
               WHEN EC_ACTION = 'YS_DSP'                THEN 'Web – Statement View (mo)'
               ELSE 'Web – Other Action (mo)'
             END AS kpi_name
      FROM   fact_web_90d
      WHERE  EC_ACTION_DATE >= :v_month_start_dt
      AND    EC_ACTION_DATE <= :v_month_end_dt
      AND   (EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
             OR EC_ACTION = 'YS_DSP')
    )
    GROUP BY kpi_name
    ORDER BY COUNT(clientid);
    COMMIT;

    -- Direct debit monthly (WEB/OHI)
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(CLIENTID), kpi_name, 'Weekly'
    FROM (
      SELECT DISTINCT CLIENTID, EVENT_ID,
             CASE
               WHEN EVENT_ID = 'DIRECT_DEBIT_CREATE_CONFIRM' THEN 'Direct Debit Setup Completed (mo)'
               WHEN EVENT_ID = 'DIRECT_DEBIT_DETAILS'        THEN 'Direct Debit Setup Started (mo)'
               ELSE 'Other Action (mo)'
             END AS kpi_name
      FROM   SRCBANK.STG_MOBILE_BANK_SERVICING
      WHERE  LOAD_BUSINESS_DATE >= :v_month_start_dt
      AND    LOAD_BUSINESS_DATE <= :v_month_end_dt
      AND    CHANNEL_ID IN ('WEB','OHI')
    )
    GROUP BY kpi_name
    ORDER BY COUNT(CLIENTID);
    COMMIT;

    -- Historic monthly CAM (replica schema)
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(CLID), kpi_name, 'Monthly'
    FROM (
      SELECT DISTINCT CLID, ACTION_NAME,
             CASE
               WHEN ACTION_NAME = 'OFR'           THEN 'Web – Offline Security Reset: Call Us (mo)'
               WHEN ACTION_NAME = 'PSK PIN RESET' THEN 'Web – Security Device PIN Reset (mo)'
               ELSE 'Web – Other Action (mo)'
             END AS kpi_name
      FROM   SRCREP.ECOMM_EVENTS
      WHERE  ACTION_DATE >= :v_month_start_dt
      AND    ACTION_DATE <= :v_month_end_dt
    )
    GROUP BY kpi_name;
    COMMIT;

    -- Monthly mobile CAM signals
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(CLIENTID), kpi_name, 'Monthly'
    FROM (
      SELECT DISTINCT CLIENTID, EC_DESCRIPTION,
             CASE
               WHEN EC_DESCRIPTION = 'MOB LOGIN PIN INCORRECT AND LOCKED'                           THEN 'Mobile – Login PIN Incorrect & Locked (mo)'
               WHEN EC_DESCRIPTION = 'BIOMETRICS ENABLED PIN ENTRY SUCCESSFUL'                      THEN 'Mobile – Biometrics Enabled, PIN Entry Success (mo)'
               WHEN EC_DESCRIPTION = 'BIOMETRICS FINGERPRINT ENABLED IN SETTINGS SUCCESSFUL'        THEN 'Mobile – Fingerprint Enabled (mo)'
               WHEN EC_DESCRIPTION = 'Face ID provided during log on is successfully verified'      THEN 'Mobile – Face ID Verified (mo)'
               WHEN EC_DESCRIPTION = 'Fingerprint provided during log on is successfully verified'  THEN 'Mobile – Fingerprint Verified (mo)'
               WHEN EC_DESCRIPTION = 'BIOMETRICS FACEIDENABLED IN SETTINGS SUCCESSFUL'              THEN 'Mobile – FaceID Enabled (mo)'
               WHEN EC_DESCRIPTION = 'RECOVER PIN SUCCESSFUL'                                       THEN 'Mobile – Recover PIN Successful (mo)'
               ELSE 'Mobile – Other Action (mo)'
             END AS kpi_name
      FROM   SRCBANK.STG_ECOMMERCE_CAM
      WHERE  EC_ACTION_DATE >= :v_month_start_dt
      AND    EC_ACTION_DATE <= :v_month_end_dt
    )
    GROUP BY kpi_name;
    COMMIT;

  END IF;
END;
/

COMMIT;


-- New web registrations (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'New Web First-Logins (wk)',
       'Weekly'
FROM   SRCBANK.STG_PIB_LOGON a
WHERE  PIB_FIRST_LOGON_DATE >= :v_week_start_dt
AND    PIB_FIRST_LOGON_DATE <= :v_week_end_dt;
COMMIT;


-- Total web logins (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT EC_SESSION_ID),
       'Web Logins – Total (wk)',
       'Weekly'
FROM   fact_web_90d
WHERE  EC_ACTION_DATE >= :v_week_start_dt
AND    EC_ACTION_DATE <= :v_week_end_dt
AND   (EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
       OR EC_ACTION = 'YS_DSP');
COMMIT;


DROP TABLE base_web_active_open PURGE;

CREATE TABLE base_web_active_open AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ DISTINCT a.CLIENTID
FROM    fact_web_90d a
JOIN    base_open_cards_or_saver b
  ON    a.CLIENTID = b.CLIENTID
WHERE  (a.EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
        OR a.EC_ACTION = 'YS_DSP');


-- 90-day web active (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Web-Active Customers 90d (wk)',
       'Weekly'
FROM   base_web_active_open;
COMMIT;


-- Web-active 90d missing contacts
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Web-Active 90d – Missing Mobile (wk)',
       'Weekly'
FROM (
  SELECT DISTINCT CLIENTID FROM base_web_active_open
  MINUS
  SELECT DISTINCT CLIENTID FROM stg_has_mobile
);
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Web-Active 90d – Missing Email (wk)',
       'Weekly'
FROM (
  SELECT DISTINCT CLIENTID FROM base_web_active_open
  MINUS
  SELECT DISTINCT CLIENTID FROM stg_has_email
);
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Web-Active 90d – Missing Mobile & Email (wk)',
       'Weekly'
FROM (
  SELECT DISTINCT CLIENTID FROM base_web_active_open
  MINUS
  SELECT DISTINCT CLIENTID FROM stg_has_any_contact
);
COMMIT;


-- 90d web active *cardholders*
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT /*+ parallel(a) parallel(b) use_hash(a b) */ COUNT(DISTINCT a.CLIENTID),
       'Web-Active 90d – Cardholders (wk)',
       'Weekly'
FROM   fact_web_90d a
JOIN   stg_cards_open b
  ON   a.CLIENTID = b.CLIENTID
WHERE  (a.EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
        OR a.EC_ACTION = 'YS_DSP');
COMMIT;


-- Monthly web meta
DECLARE
  is_new_month BOOLEAN;
BEGIN
  is_new_month := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) >
                  EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)
                  OR (EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) = 1);
  IF is_new_month THEN
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT EC_SESSION_ID),
           'Web Logins – Total (mo)',
           'Monthly'
    FROM   fact_web_90d
    WHERE  EC_ACTION_DATE >= :v_month_start_dt
    AND    EC_ACTION_DATE <= :v_month_end_dt
    AND   (EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
           OR EC_ACTION = 'YS_DSP');
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT CLIENTID),
           'Web Logins – Unique (mo)',
           'Monthly'
    FROM   fact_web_90d
    WHERE  EC_ACTION_DATE >= :v_month_start_dt
    AND    EC_ACTION_DATE <= :v_month_end_dt
    AND   (EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
           OR EC_ACTION = 'YS_DSP');
    COMMIT;
  END IF;
END;
/

COMMIT;


/*==========================
  Mobile feature actions
==========================*/

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(kpi_name), kpi_name, 'Weekly'
FROM (
  SELECT CASE
           WHEN EVENT_ID IN ('UPDATE_STATEMENT_PREFERENCES_CREDITACCOUNT',
                             'UPDATE_STATEMENT_PREFERENCES_DEBITACCOUNT',
                             'UPDATE_STATEMENT_PREFERENCES') THEN 'Update to Paperless Preference in MIB'
           WHEN EVENT_ID = 'UPDATE_STATEMENT_PREFERENCES_ATLOGIN'       THEN 'Update to Paperless Preference at MIB Login'
           WHEN EVENT_ID = 'HSBC_MOB__3DS_TRANSACTION_SUCCESS'          THEN 'No of Transactions Authenticated Using 3DS App Auth'
           WHEN EVENT_ID = 'VIEW_PIN'                                   THEN 'No of PIN views in MIB (weekly)'
           ELSE 'Mobile – Other Action (wk)'
         END AS kpi_name
  FROM   SRCBANK.STG_MOBILE_BANK_SERVICING
  WHERE  LOAD_BUSINESS_DATE >= :v_week_start_dt
  AND    LOAD_BUSINESS_DATE <= :v_week_end_dt
  AND    CHANNEL_ID NOT IN ('WEB','OHI')
) t
GROUP BY kpi_name;

COMMIT;


-- Balance transfers weekly (mobile/web)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.SESSION_CORRELATION),
       'No of Balance Transfers in MIB',
       'Weekly'
FROM   SRCBANK.STG_MOBILE_BANK_SERVICING a
WHERE  a.LOAD_BUSINESS_DATE >= :v_week_start_dt
AND    a.LOAD_BUSINESS_DATE <= :v_week_end_dt
AND    a.EVENT_ID = 'POST_BALANCE_TRANSFERS'
AND    a.CHANNEL_ID NOT IN ('WEB','OHI');
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.SESSION_CORRELATION),
       'No of Balance Transfers in PIB',
       'Weekly'
FROM   SRCBANK.STG_MOBILE_BANK_SERVICING a
WHERE  a.LOAD_BUSINESS_DATE >= :v_week_start_dt
AND    a.LOAD_BUSINESS_DATE <= :v_week_end_dt
AND    a.EVENT_ID = 'POST_BALANCE_TRANSFERS'
AND    a.CHANNEL_ID IN ('WEB','OHI');
COMMIT;


-- App 3DS weekly/monthly
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Customers Using App 3DS (wk)',
       'Weekly'
FROM   SRCBANK.STG_MOBILE_BANK_SERVICING a
WHERE  a.EVENT_ID = 'HSBC_MOB__3DS_TRANSACTION_SUCCESS'
AND    a.LOAD_BUSINESS_DATE >= :v_week_start_dt
AND    a.LOAD_BUSINESS_DATE <= :v_week_end_dt
AND    a.CHANNEL_ID NOT IN ('WEB','OHI');
COMMIT;

DECLARE
  is_new_month BOOLEAN;
BEGIN
  is_new_month := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) >
                  EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)
                  OR (EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) = 1
                  AND EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14) = 12);
  IF is_new_month THEN
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT a.CLIENTID),
           'Customers Using App 3DS (mo)',
           'Monthly'
    FROM   SRCBANK.STG_MOBILE_BANK_SERVICING a
    WHERE  a.EVENT_ID = 'HSBC_MOB__3DS_TRANSACTION_SUCCESS'
    AND    a.LOAD_BUSINESS_DATE >= :v_month_start_dt
    AND    a.LOAD_BUSINESS_DATE <= :v_month_end_dt
    AND    a.CHANNEL_ID NOT IN ('WEB','OHI');
    COMMIT;

    -- Mobile monthly bundle (activation/updates/pin)
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(kpi_name), kpi_name, 'Monthly'
    FROM (
      SELECT EVENT_ID, CLIENTID,
             CASE
               WHEN EVENT_ID = 'DOMAIN_CARD_ACTIVATION'                                THEN 'Mobile – Card Activations (mo)'
               WHEN EVENT_ID = 'UPDATE_CUSTOMER_EMAIL_ADDRESSES'                        THEN 'Mobile – Email Updates (mo)'
               WHEN EVENT_ID IN ('UPDATE_CUSTOMER_HOME_NUMBERS','DELETE_CUSTOMER_HOME_NUMBERS',
                                  'UPDATE_CUSTOMER_WORK_TELEPHONE_NUMBERS','UPDATE_CUSTOMER_MOBILE_TELEPHONE_NUMBER',
                                  'DELETE_CUSTOMER_WORK_TELEPHONE_NUMBERS')             THEN 'Mobile – Phone Updates (mo)'
               WHEN EVENT_ID IN ('UPDATE_CUSTOMER_HOME_ADDRESS','POST_UPDATED')         THEN 'Mobile – Address Updates (mo)'
               WHEN EVENT_ID = 'HSBC_MOB__3DS_TRANSACTION_SUCCESS'                       THEN 'Mobile – App 3DS Transactions (mo)'
               WHEN EVENT_ID = 'VIEW_PIN'                                               THEN 'Mobile – PIN Views (mo)'
               ELSE 'Mobile – Other Action (mo)'
             END AS kpi_name
      FROM   SRCBANK.STG_MOBILE_BANK_SERVICING
      WHERE  LOAD_BUSINESS_DATE >= :v_month_start_dt
      AND    LOAD_BUSINESS_DATE <= :v_month_end_dt
      AND    CHANNEL_ID NOT IN ('WEB','OHI')
    )
    GROUP BY kpi_name;
    COMMIT;

    -- Balance transfers monthly
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT a.SESSION_CORRELATION),
           'Mobile – Balance Transfers (mo)',
           'Monthly'
    FROM   SRCBANK.STG_MOBILE_BANK_SERVICING a
    WHERE  a.LOAD_BUSINESS_DATE >= :v_month_start_dt
    AND    a.LOAD_BUSINESS_DATE <= :v_month_end_dt
    AND    a.EVENT_ID = 'POST_BALANCE_TRANSFERS'
    AND    a.CHANNEL_ID NOT IN ('WEB','OHI');
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT a.SESSION_CORRELATION),
           'Web – Balance Transfers (mo)',
           'Monthly'
    FROM   SRCBANK.STG_MOBILE_BANK_SERVICING a
    WHERE  a.LOAD_BUSINESS_DATE >= :v_month_start_dt
    AND    a.LOAD_BUSINESS_DATE <= :v_month_end_dt
    AND    a.EVENT_ID = 'POST_BALANCE_TRANSFERS'
    AND    a.CHANNEL_ID IN ('WEB','OHI');
    COMMIT;

    -- Cross-channel (both web & mobile) monthly
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT a.CLIENTID),
           'Cross-Channel Users (Web & Mobile) (mo)',
           'Monthly'
    FROM   fact_mobile_90d a
    WHERE  a.LOAD_BUSINESS_DATE >= :v_month_start_dt
    AND    a.LOAD_BUSINESS_DATE <= :v_month_end_dt
    AND    a.CHANNEL_ID = 'MIB'
    AND    a.CLIENTID IN (
             SELECT DISTINCT b.CLIENTID
             FROM   fact_web_90d b
             WHERE  b.EC_ACTION_DATE >= :v_month_start_dt
             AND    b.EC_ACTION_DATE <= :v_month_end_dt
             UNION
             SELECT DISTINCT c.CLIENTID
             FROM   fact_mobile_90d c
             WHERE  c.LOAD_BUSINESS_DATE >= :v_month_start_dt
             AND    c.LOAD_BUSINESS_DATE <= :v_month_end_dt
             AND    c.CHANNEL_ID IN ('WEB','OHI')
           );
    COMMIT;
  END IF;
END;
/

COMMIT;


/*==========================
  Mobile-only / Web-only splits
==========================*/

DROP TABLE fact_mobile_90d_open PURGE;

CREATE TABLE fact_mobile_90d_open AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ a.CLIENTID, a.CHANNEL_ID, a.LOAD_BUSINESS_DATE
FROM    fact_mobile_90d a
JOIN    base_open_cards_or_saver b
  ON    a.CLIENTID = b.CLIENTID;


-- Web-only active (90d)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(a.CLIENTID),
       'Web-Only Active (90d) (wk)',
       'Weekly'
FROM   base_web_active_open a
WHERE  a.CLIENTID NOT IN (
  SELECT b.CLIENTID FROM fact_mobile_90d_open b WHERE b.CHANNEL_ID = 'MIB'
);
COMMIT;


-- Mobile-only active (90d)
DROP TABLE tmp_web_not_mobile PURGE;

CREATE TABLE tmp_web_not_mobile AS
SELECT a.CLIENTID FROM base_web_active_open a
UNION
SELECT b.CLIENTID FROM fact_mobile_90d_open b WHERE b.CHANNEL_ID = 'PIB';

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Mobile-Only Active (90d) (wk)',
       'Weekly'
FROM   fact_mobile_90d_open a
WHERE  a.CHANNEL_ID = 'MIB'
AND    a.CLIENTID NOT IN (SELECT CLIENTID FROM tmp_web_not_mobile);
COMMIT;

DROP TABLE tmp_web_not_mobile PURGE;


-- MIB totals (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT SESSION_CORRELATION),
       'Mobile Logins – Total (wk)',
       'Weekly'
FROM   fact_mobile_90d
WHERE  LOAD_BUSINESS_DATE >= :v_week_start_dt
AND    LOAD_BUSINESS_DATE <= :v_week_end_dt
AND    CHANNEL_ID = 'MIB';
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Mobile Logins – Unique (wk)',
       'Weekly'
FROM   fact_mobile_90d_open a
WHERE  a.LOAD_BUSINESS_DATE >= :v_week_start_dt
AND    a.LOAD_BUSINESS_DATE <= :v_week_end_dt
AND    a.CHANNEL_ID = 'MIB';
COMMIT;


-- 90d / 30d mobile-active (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Mobile-Active Customers 90d (wk)',
       'Weekly'
FROM   fact_mobile_90d_open
WHERE  CHANNEL_ID = 'MIB';
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Mobile-Active Customers 30d (wk)',
       'Weekly'
FROM   fact_mobile_90d_open
WHERE  CHANNEL_ID = 'MIB'
AND    LOAD_BUSINESS_DATE >= NEXT_DAY(SYSDATE,'SATURDAY')-37;
COMMIT;


-- Mobile-active missing contacts (wk)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Mobile-Active 90d – Missing Mobile (wk)',
       'Weekly'
FROM (
  SELECT DISTINCT CLIENTID FROM fact_mobile_90d_open WHERE CHANNEL_ID = 'MIB'
  MINUS
  SELECT DISTINCT CLIENTID FROM stg_has_mobile
);
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Mobile-Active 90d – Missing Email (wk)',
       'Weekly'
FROM (
  SELECT DISTINCT CLIENTID FROM fact_mobile_90d_open WHERE CHANNEL_ID = 'MIB'
  MINUS
  SELECT DISTINCT CLIENTID FROM stg_has_email
);
COMMIT;

DROP TABLE stg_has_email PURGE;
DROP TABLE stg_has_mobile PURGE;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Mobile-Active 90d – Missing Mobile & Email (wk)',
       'Weekly'
FROM (
  SELECT DISTINCT CLIENTID FROM fact_mobile_90d_open WHERE CHANNEL_ID = 'MIB'
  MINUS
  SELECT DISTINCT CLIENTID FROM stg_has_any_contact
);
COMMIT;

DROP TABLE stg_has_any_contact PURGE;


-- 90d mobile-active *cardholders*
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT /*+ parallel(a) parallel(b) use_hash(a b) */ COUNT(DISTINCT a.CLIENTID),
       'Mobile-Active 90d – Cardholders (wk)',
       'Weekly'
FROM   fact_mobile_90d a
JOIN   stg_cards_open b
  ON   a.CLIENTID = b.CLIENTID
WHERE  a.CHANNEL_ID = 'MIB';
COMMIT;


-- Monthly mobile totals
DECLARE
  is_new_month BOOLEAN;
BEGIN
  is_new_month := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) >
                  EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)
                  OR EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) = 1;
  IF is_new_month THEN
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT SESSION_CORRELATION),
           'Mobile Logins – Total (mo)',
           'Monthly'
    FROM   fact_mobile_90d
    WHERE  LOAD_BUSINESS_DATE >= :v_month_start_dt
    AND    LOAD_BUSINESS_DATE <= :v_month_end_dt
    AND    CHANNEL_ID = 'MIB';
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT CLIENTID),
           'Mobile Logins – Unique (mo)',
           'Monthly'
    FROM   fact_mobile_90d_open
    WHERE  LOAD_BUSINESS_DATE >= :v_month_start_dt
    AND    LOAD_BUSINESS_DATE <= :v_month_end_dt
    AND    CHANNEL_ID = 'MIB';
    COMMIT;
  END IF;
END;
/

DROP TABLE fact_mobile_90d_open PURGE;


-- Product-active cardholders (90/60/30 days)
DROP TABLE fact_cards_active_90d PURGE;

CREATE TABLE fact_cards_active_90d AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ DISTINCT a.CLIENTID
FROM    stg_cards_open a
JOIN    SRCBANK.STG_CREDIT_CARD_TRANSACTION b
  ON    a.CC_ACCOUNT_NUMBER = b.CC_ACCOUNT_NUMBER
WHERE   b.CC_LOAD_DATE >  NEXT_DAY(SYSDATE,'SUNDAY')-98
AND     b.CC_LOAD_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7
AND     b.CC_BILLED_AMOUNT <> 0;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(CLIENTID),
       'Cardholders – Product-Active 90d (wk)',
       'Weekly'
FROM   fact_cards_active_90d;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Cardholders – Product-Active 60d (wk)',
       'Weekly'
FROM   stg_cards_open a
JOIN   SRCBANK.STG_CREDIT_CARD_TRANSACTION b
  ON   a.CC_ACCOUNT_NUMBER = b.CC_ACCOUNT_NUMBER
WHERE  b.CC_LOAD_DATE >  NEXT_DAY(SYSDATE,'SATURDAY')-68
AND    b.CC_LOAD_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7
AND    b.CC_BILLED_AMOUNT <> 0;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Cardholders – Product-Active 30d (wk)',
       'Weekly'
FROM   stg_cards_open a
JOIN   SRCBANK.STG_CREDIT_CARD_TRANSACTION b
  ON   a.CC_ACCOUNT_NUMBER = b.CC_ACCOUNT_NUMBER
WHERE  b.CC_LOAD_DATE >  NEXT_DAY(SYSDATE,'SATURDAY')-38
AND    b.CC_LOAD_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7
AND    b.CC_BILLED_AMOUNT <> 0;
COMMIT;


/*==========================
  Web/Mobile recency buckets
==========================*/

DROP TABLE agg_web_last_login PURGE;

CREATE TABLE agg_web_last_login AS
SELECT  DISTINCT a.CLIENTID, MAX(a.EC_ACTION_DATE) AS LAST_LOGIN
FROM    fact_web_90d a
JOIN    base_web_active_open b
  ON    a.CLIENTID = b.CLIENTID
WHERE  (a.EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
        OR a.EC_ACTION = 'YS_DSP')
GROUP BY a.CLIENTID;

DROP TABLE fact_web_90d PURGE;
DROP TABLE base_web_active_open PURGE;

DROP TABLE dim_web_recency PURGE;

CREATE TABLE dim_web_recency AS
SELECT  a.CLIENTID,
        a.LAST_LOGIN,
        CASE
          WHEN a.LAST_LOGIN BETWEEN NEXT_DAY(SYSDATE,'SUNDAY')-14 AND NEXT_DAY(SYSDATE,'SATURDAY')-7 THEN 'Web Recency 0–7d'
          WHEN a.LAST_LOGIN BETWEEN NEXT_DAY(SYSDATE,'SUNDAY')-21 AND NEXT_DAY(SYSDATE,'SATURDAY')-14 THEN 'Web Recency 8–14d'
          WHEN a.LAST_LOGIN BETWEEN NEXT_DAY(SYSDATE,'SUNDAY')-37 AND NEXT_DAY(SYSDATE,'SATURDAY')-21 THEN 'Web Recency 15–30d'
          WHEN a.LAST_LOGIN BETWEEN NEXT_DAY(SYSDATE,'SUNDAY')-67 AND NEXT_DAY(SYSDATE,'SATURDAY')-37 THEN 'Web Recency 31–60d'
          WHEN a.LAST_LOGIN BETWEEN NEXT_DAY(SYSDATE,'SUNDAY')-97 AND NEXT_DAY(SYSDATE,'SATURDAY')-67 THEN 'Web Recency 61–90d'
          ELSE 'Web Recency Unknown'
        END AS METRIC
FROM    agg_web_last_login a;

-- Unique weekly web logins
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Unique Weekly PIB Logins',
       'Weekly'
FROM   dim_web_recency
WHERE  METRIC = 'Web Recency 0–7d';
COMMIT;

DROP TABLE agg_web_last_login PURGE;

-- Mobile recency
DROP TABLE dim_mobile_recency PURGE;

CREATE TABLE dim_mobile_recency AS
SELECT  a.CLIENTID,
        a.LOAD_BUSINESS_DATE AS LAST_LOGIN,
        CASE
          WHEN a.LOAD_BUSINESS_DATE BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-14 AND NEXT_DAY(SYSDATE,'SATURDAY')-7  THEN 'Mobile Recency 0–7d'
          WHEN a.LOAD_BUSINESS_DATE BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-21 AND NEXT_DAY(SYSDATE,'SATURDAY')-14 THEN 'Mobile Recency 8–14d'
          WHEN a.LOAD_BUSINESS_DATE BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-37 AND NEXT_DAY(SYSDATE,'SATURDAY')-21 THEN 'Mobile Recency 15–30d'
          WHEN a.LOAD_BUSINESS_DATE BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-67 AND NEXT_DAY(SYSDATE,'SATURDAY')-37 THEN 'Mobile Recency 31–60d'
          WHEN a.LOAD_BUSINESS_DATE BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-97 AND NEXT_DAY(SYSDATE,'SATURDAY')-67 THEN 'Mobile Recency 61–90d'
          ELSE 'Mobile Recency Unknown'
        END AS METRIC
FROM    (
  SELECT /*+ parallel(a) parallel(b) use_hash(a b) */
         a.CLIENTID, a.CHANNEL_ID, MAX(a.LOAD_BUSINESS_DATE) AS LOAD_BUSINESS_DATE
  FROM   fact_mobile_90d a
  JOIN   base_open_cards_or_saver b
    ON   a.CLIENTID = b.CLIENTID
  GROUP BY a.CLIENTID, a.CHANNEL_ID
) a
WHERE   a.CHANNEL_ID = 'MIB';


-- Digital recency (union of web & mobile)
DROP TABLE dim_digital_recency PURGE;

CREATE TABLE dim_digital_recency AS
SELECT  d.CLIENTID,
        MAX(d.LAST_LOGIN) AS LAST_LOGIN,
        CASE
          WHEN MAX(d.LAST_LOGIN) >= NEXT_DAY(SYSDATE,'SATURDAY')-13 THEN 'Digital Recency 0–7d'
          WHEN MAX(d.LAST_LOGIN) >= NEXT_DAY(SYSDATE,'SATURDAY')-21 AND MAX(d.LAST_LOGIN) < NEXT_DAY(SYSDATE,'SATURDAY')-13 THEN 'Digital Recency 8–14d'
          WHEN MAX(d.LAST_LOGIN) >= NEXT_DAY(SYSDATE,'SATURDAY')-37 AND MAX(d.LAST_LOGIN) < NEXT_DAY(SYSDATE,'SATURDAY')-21 THEN 'Digital Recency 15–30d'
          WHEN MAX(d.LAST_LOGIN) >= NEXT_DAY(SYSDATE,'SATURDAY')-67 AND MAX(d.LAST_LOGIN) < NEXT_DAY(SYSDATE,'SATURDAY')-37 THEN 'Digital Recency 31–60d'
          WHEN MAX(d.LAST_LOGIN) <  NEXT_DAY(SYSDATE,'SATURDAY')-67 THEN 'Digital Recency 61–90d'
          ELSE 'Digital Recency Unknown'
        END AS METRIC
FROM   (
  SELECT CLIENTID, LAST_LOGIN FROM dim_web_recency
  UNION
  SELECT CLIENTID, LAST_LOGIN FROM dim_mobile_recency
) d
GROUP BY d.CLIENTID;


-- Count customers by recency (web & mobile)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID), METRIC, 'Weekly'
FROM   dim_web_recency
GROUP BY METRIC;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID), METRIC, 'Weekly'
FROM   dim_mobile_recency
GROUP BY METRIC
ORDER BY METRIC;
COMMIT;


-- Mobile recency intersect product-active 90d
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       CASE a.METRIC
         WHEN 'Mobile Recency 0–7d'  THEN 'Mobile Recency 0–7d ∩ Product-Active 90d (wk)'
         WHEN 'Mobile Recency 8–14d' THEN 'Mobile Recency 8–14d ∩ Product-Active 90d (wk)'
         WHEN 'Mobile Recency 15–30d' THEN 'Mobile Recency 15–30d ∩ Product-Active 90d (wk)'
         WHEN 'Mobile Recency 31–60d' THEN 'Mobile Recency 31–60d ∩ Product-Active 90d (wk)'
         WHEN 'Mobile Recency 61–90d' THEN 'Mobile Recency 61–90d ∩ Product-Active 90d (wk)'
       END AS kpi_name,
       'Weekly'
FROM   dim_mobile_recency a
JOIN   fact_cards_active_90d b
  ON   a.CLIENTID = b.CLIENTID
GROUP BY a.METRIC;
COMMIT;


-- Special 91–98d bucket vs 98d product-active
DROP TABLE fact_cards_active_98d PURGE;

CREATE TABLE fact_cards_active_98d AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ DISTINCT a.CLIENTID
FROM    stg_cards_open a
JOIN    SRCBANK.STG_CREDIT_CARD_TRANSACTION b
  ON    a.CC_ACCOUNT_NUMBER = b.CC_ACCOUNT_NUMBER
WHERE   b.CC_LOAD_DATE >  NEXT_DAY(SYSDATE,'SUNDAY')-105
AND     b.CC_LOAD_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-98
AND     b.CC_BILLED_AMOUNT <> 0;

DROP TABLE fact_mobile_98d PURGE;

CREATE TABLE fact_mobile_98d AS
SELECT  DISTINCT CLIENTID, LOAD_BUSINESS_DATE, SESSION_CORRELATION,
        CASE WHEN CHANNEL_ID IN ('WEB','OHI') THEN 'PIB' ELSE 'MIB' END AS CHANNEL_ID
FROM    SRCBANK.STG_MOBILE_BANK_SERVICING
WHERE   LOAD_BUSINESS_DATE >  NEXT_DAY(SYSDATE,'SUNDAY')-105
AND     LOAD_BUSINESS_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7;

DROP TABLE fact_mobile_98d_open PURGE;

CREATE TABLE fact_mobile_98d_open AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */
        a.CLIENTID, a.CHANNEL_ID, MAX(a.LOAD_BUSINESS_DATE) AS LOAD_BUSINESS_DATE
FROM    fact_mobile_98d a
JOIN    base_open_cards_or_saver b
  ON    a.CLIENTID = b.CLIENTID
GROUP BY a.CLIENTID, a.CHANNEL_ID;

DROP TABLE dim_mobile_recency_98 PURGE;

CREATE TABLE dim_mobile_recency_98 AS
SELECT  a.CLIENTID,
        a.LOAD_BUSINESS_DATE AS LAST_LOGIN,
        CASE
          WHEN a.LOAD_BUSINESS_DATE BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-105
                                        AND     NEXT_DAY(SYSDATE,'SATURDAY')-98
          THEN 'Mobile Recency 91–98d'
          ELSE 'Mobile Recency Unknown'
        END AS METRIC
FROM    fact_mobile_98d_open a
WHERE   a.CHANNEL_ID = 'MIB';

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Mobile Recency 91–98d ∩ Product-Active 98d (wk)',
       'Weekly'
FROM   dim_mobile_recency_98 a
JOIN   fact_cards_active_98d b
  ON   a.CLIENTID = b.CLIENTID;
COMMIT;

DROP TABLE fact_cards_active_98d PURGE;
DROP TABLE fact_mobile_98d PURGE;
DROP TABLE fact_mobile_98d_open PURGE;
DROP TABLE dim_mobile_recency_98 PURGE;


-- Mobile-active ∩ product-active 90d
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Mobile-Active 90d ∩ Product-Active 90d (wk)',
       'Weekly'
FROM   fact_cards_active_90d a
JOIN   dim_mobile_recency b
  ON   a.CLIENTID = b.CLIENTID
WHERE  b.LAST_LOGIN >= :v_dt_minus_90
AND    b.LAST_LOGIN <= :v_week_end_dt;
COMMIT;


-- Digital recency ∩ product-active 90d (bands)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       REPLACE(METRIC,'Digital Recency','Digital Recency') || ' ∩ Product-Active 90d (wk)',
       'Weekly'
FROM   dim_digital_recency a
JOIN   fact_cards_active_90d b
  ON   a.CLIENTID = b.CLIENTID
GROUP BY METRIC;
COMMIT;

-- Digital-active ∩ product-active 90d (overall)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Digital-Active 90d ∩ Product-Active 90d (wk)',
       'Weekly'
FROM   dim_digital_recency a
JOIN   fact_cards_active_90d b
  ON   a.CLIENTID = b.CLIENTID;
COMMIT;


-- Digital-active customers (90d / 30d) with open product
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Digital-Active Customers 90d (wk)',
       'Weekly'
FROM   dim_digital_recency a
JOIN   base_open_cards_or_saver b
  ON   a.CLIENTID = b.CLIENTID
WHERE  a.LAST_LOGIN >= :v_dt_minus_90
AND    a.LAST_LOGIN <= :v_week_end_dt;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Digital-Active Customers 30d (wk)',
       'Weekly'
FROM   dim_digital_recency a
JOIN   base_open_cards_or_saver b
  ON   a.CLIENTID = b.CLIENTID
WHERE  a.LAST_LOGIN >= :v_dt_minus_30
AND    a.LAST_LOGIN <= :v_week_end_dt;
COMMIT;


DROP TABLE dim_web_recency PURGE;
DROP TABLE dim_mobile_recency PURGE;
DROP TABLE fact_cards_active_90d PURGE;


/*==========================
  Acquisition T-90 cohorts
==========================*/

DROP TABLE fact_cards_open_wk90 PURGE;

CREATE TABLE fact_cards_open_wk90 AS
SELECT *
FROM   stg_cards_open
WHERE  CC_DATE_OPENED >= NEXT_DAY(SYSDATE,'SUNDAY')-105
AND    CC_DATE_OPENED <= NEXT_DAY(SYSDATE,'SATURDAY')-98;


DROP TABLE stg_mobile_first_active_90 PURGE;

CREATE TABLE stg_mobile_first_active_90 AS
SELECT  CLIENTID,
        MIN(EVENT_TIME) AS FIRST_LOGIN,
        CASE
          WHEN MIN(LOAD_BUSINESS_DATE) BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-97 AND NEXT_DAY(SYSDATE,'SATURDAY')-67 THEN 'NTB Cards (T-90) – First Mobile within 0–30d'
          WHEN MIN(LOAD_BUSINESS_DATE) BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-67 AND NEXT_DAY(SYSDATE,'SATURDAY')-37 THEN 'NTB Cards (T-90) – First Mobile within 31–60d'
          WHEN MIN(LOAD_BUSINESS_DATE) BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-37 AND NEXT_DAY(SYSDATE,'SATURDAY')-7  THEN 'NTB Cards (T-90) – First Mobile within 61–90d'
          ELSE 'Mobile – First Login Unknown'
        END AS METRIC
FROM    SRCBANK.STG_MOBILE_BANK_SERVICING
WHERE   LOAD_BUSINESS_DATE BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-97 AND NEXT_DAY(SYSDATE,'SATURDAY')-7
AND     CHANNEL_ID NOT IN ('WEB','OHI')
GROUP BY CLIENTID;


INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'NTB Cards (T-90) – First Mobile within 90d (wk)',
       'Weekly'
FROM   fact_cards_open_wk90 a
JOIN   stg_mobile_first_active_90 b
  ON   a.CLIENTID = b.CLIENTID;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(a.CLIENTID),
       b.METRIC,
       'Weekly'
FROM   fact_cards_open_wk90 a
JOIN   stg_mobile_first_active_90 b
  ON   a.CLIENTID = b.CLIENTID
GROUP BY b.METRIC;
COMMIT;


DROP TABLE stg_web_first_active_90 PURGE;

CREATE TABLE stg_web_first_active_90 AS
SELECT  CLIENTID, MIN(EC_ACTION_DATE) AS FIRST_LOGIN
FROM    SRCBANK.STG_ECOMMERCE_MIA
WHERE   EC_ACTION_DATE BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-97 AND NEXT_DAY(SYSDATE,'SATURDAY')-7
GROUP BY CLIENTID;


DROP TABLE stg_digital_first_active_90 PURGE;

CREATE TABLE stg_digital_first_active_90 AS
SELECT  a.CLIENTID,
        MIN(a.FIRST_LOGIN) AS LAST_LOGIN,
        CASE
          WHEN MIN(a.FIRST_LOGIN) BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-97 AND NEXT_DAY(SYSDATE,'SATURDAY')-67 THEN 'NTB Cards (T-90) – First Digital within 0–30d'
          WHEN MIN(a.FIRST_LOGIN) BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-67 AND NEXT_DAY(SYSDATE,'SATURDAY')-37 THEN 'NTB Cards (T-90) – First Digital within 31–60d'
          WHEN MIN(a.FIRST_LOGIN) BETWEEN NEXT_DAY(SYSDATE,'SATURDAY')-37 AND NEXT_DAY(SYSDATE,'SATURDAY')-7  THEN 'NTB Cards (T-90) – First Digital within 61–90d'
          ELSE 'Digital – First Login Unknown'
        END AS METRIC
FROM   (
  SELECT CLIENTID, FIRST_LOGIN FROM stg_web_first_active_90
  UNION
  SELECT CLIENTID, FIRST_LOGIN FROM stg_mobile_first_active_90
) a
GROUP BY a.CLIENTID;


INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'NTB Cards (T-90) – First Digital within 90d (wk)',
       'Weekly'
FROM   fact_cards_open_wk90 a
JOIN   stg_digital_first_active_90 b
  ON   a.CLIENTID = b.CLIENTID;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       b.METRIC,
       'Weekly'
FROM   fact_cards_open_wk90 a
JOIN   stg_digital_first_active_90 b
  ON   a.CLIENTID = b.CLIENTID
GROUP BY b.METRIC;
COMMIT;


-- Card opens T-90 (overall)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Card Opens During Week T-90 (wk)',
       'Weekly'
FROM   fact_cards_open_wk90;
COMMIT;

-- NTB T-90 paperless
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'NTB Cards (T-90) – Paperless Statements (wk)',
       'Weekly'
FROM   fact_cards_open_wk90
WHERE  CC_STMT_FLAG IS NOT NULL;
COMMIT;


DROP TABLE fact_cards_open_wk90 PURGE;


-- Excluding retail source codes (sanitized list retained)
DROP TABLE fact_cards_open_wk90_noretail PURGE;

CREATE TABLE fact_cards_open_wk90_noretail AS
SELECT *
FROM   stg_cards_open
WHERE  CC_DATE_OPENED BETWEEN NEXT_DAY(SYSDATE,'SUNDAY')-105 AND NEXT_DAY(SYSDATE,'SATURDAY')-98
AND    CA_SOURCE_CODE NOT IN (
  'MC01','MC02','MC03','MC04','MC05','MC06','MC07','MC08','MC09','MC10','MC11','MC12','MC13','MC14','MC15','MC16','MC17','MC18','MC19','MC20',
  'MC21','MC22','MC23','MC24','MC25','MC26','MC27','MC28','MC29','MC30','MC31','MC32','MC33','MC34','MC35','MC36','MC37','MC38','MC39','MC40',
  'MC41','MC42','MC43','MC44','MC45','MC46','MC47','MC48','MC49','MC50','MC51','MC52','MC53','MC54','MC55','MC56','MC57','MC58','MC59','MC60',
  'MC61','MC62','MC63','MC64','MC65','MC66','MC67','MC68','MC69','MC70','MC71','MC72','MC73','MC74','MC75','MC76','MC77','MC78','MC79','MC80',
  'MC81','MC82','MC83','MC84','MC85','MC86','MC87','MC88','MC89','MC90','MC91','MC92','MC93','MC94','MC95','MC96','MC97','MC98','MC99',
  'MD01','MD02','MD03','MD04','MD05','MD06','MD07','MD08','MD09','MD10','MD11','MD12','MD13','MD14','MD15','MD16','MD17','MD18','MD19','MD20',
  'MD21','MD22','MD23','MD24','MD25','MD26','MD27','MD28','MD29','MD30','MD31','MD32','MD33','MD34','MD35','MD36','MD37','MD38','MD39','MD40',
  'MD41','MD42','MD43','MD44','MD45','MD46','MD47','MD48','MD49','MD50','MD51','MD52','MD53','MD54','MD55','MD56','MD57','MD58','MD59','MD60',
  'MD61','MD62','MD63','MD64','MD65','MD66','ME01','ME02','ME03','ME04','ME05','ME06','ME07','ME08',
  'MF01','MF02','MF03','MF04','MF05','MF06','MF07','MF08','MF09','MF10','MF11','MF12','MF13','MF14','MF15','MF16','MF17','MF18','MF19','MF20',
  'MF21','MF22','MF23','MF24','MF25','MF26','MF27',
  'MP01','MP02',
  'MS01','MS02','MS03','MS04','MS05','MS06','MS07','MS08','MS09','MS10','MS11','MS12','MS13','MS14','MS15','MS16',
  'MT01','MT02','MT03','MT04','MT05','MT06','MT07','MT08','MT09','MT10','MT11','MT12','MT13','MT14','MT15','MT16','MT17','MT18','MT19','MT20',
  'MT21','MT22','MT23','MT24','MT25','MT26','MT27','MT28','MT29','MT30','MT31','MT32','MT33','MT34','MT35','MT36','MT37','MT38','MT39','MT40',
  'MT41','MT42','MT43','MT44','MT45','MT46','MT47','MT48','MT49','MT50','MT51','MT52','MT53','MT54','MT55','MT56','MT57','MT58','MT59','MT60',
  'MT61','MT62','MT63','MT64','MT65','MT66',
  'MU01','MU02','MU03','MU04','MU05','MU06','MU07','MU08','MU09','MU10','MU11','MU12','MU13','MU14','MU15','MU16','MU17','MU18','MU19','MU20',
  'MU21','MU22','MU23','MU24','MU25'
);


-- Cohort metrics excluding retail
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Card Opens During Week T-90 – Excl. Retail (wk)',
       'Weekly'
FROM   fact_cards_open_wk90_noretail;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'NTB Cards (T-90) – First Digital within 90d – Excl. Retail (wk)',
       'Weekly'
FROM   fact_cards_open_wk90_noretail a
JOIN   stg_digital_first_active_90 b
  ON   a.CLIENTID = b.CLIENTID;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'NTB Cards (T-90) – First Mobile within 90d – Excl. Retail (wk)',
       'Weekly'
FROM   fact_cards_open_wk90_noretail a
JOIN   stg_mobile_first_active_90 b
  ON   a.CLIENTID = b.CLIENTID;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'NTB Cards (T-90) – Paperless Statements – Excl. Retail (wk)',
       'Weekly'
FROM   fact_cards_open_wk90_noretail
WHERE  CC_STMT_FLAG IS NOT NULL;
COMMIT;

DROP TABLE fact_cards_open_wk90_noretail PURGE;
DROP TABLE stg_digital_first_active_90 PURGE;
DROP TABLE stg_web_first_active_90 PURGE;
DROP TABLE stg_mobile_first_active_90 PURGE;


/*==========================
  Contact Centre / IVR (mo)
==========================*/

DROP TABLE fact_ccc_calls PURGE;

CREATE TABLE fact_ccc_calls AS
SELECT  a.*,
        b.CLIENTID
FROM    src_ccc_calls a
LEFT JOIN SRCBANK.STG_CDU_NUMBER_LOOKUP b
       ON CAST(a.CIN AS VARCHAR2(14)) = CAST(b.CDU_NUMBER AS VARCHAR2(14))
WHERE   a.CALL_DATE >= ADD_MONTHS(TRUNC(SYSDATE,'MONTH'),-1);


DECLARE
  is_new_month BOOLEAN;
BEGIN
  is_new_month := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) >
                  EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)
                  OR (EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) = 1
                  AND EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14) = 12);

  IF is_new_month THEN
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(a.ACTIVATE_CARD),
           'Contact-Centre – Card Activations (mo)',
           'Monthly'
    FROM   fact_ccc_calls a;
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(*),
           'Contact-Centre – Contact Updates (mo)',
           'Monthly'
    FROM (
      SELECT * FROM fact_ccc_calls WHERE ADDRESS_CHANGE IS NOT NULL
      UNION ALL
      SELECT * FROM fact_ccc_calls WHERE EMAIL_CHANGE IS NOT NULL
    );
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(a.CLI),
           'Contact-Centre – CLI (mo)',
           'Monthly'
    FROM   fact_ccc_calls a
    WHERE  a.CLI = 'CreditLimitIncrease';
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(a.BALANCE_TRANSFER),
           'Contact-Centre – Balance Transfers (mo)',
           'Monthly'
    FROM   fact_ccc_calls a;
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(*),
           'Contact-Centre – Calls (mo)',
           'Monthly'
    FROM   fact_ccc_calls;
    COMMIT;
  END IF;
END;
/

COMMIT;

DROP TABLE src_ccc_calls PURGE;


-- Digitally active (open product) used CCC this month / not
DROP TABLE da_open_cc_esa_base PURGE;

CREATE TABLE da_open_cc_esa_base AS
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ DISTINCT a.CLIENTID, a.LAST_LOGIN
FROM    dim_digital_recency a
JOIN    base_open_cards_or_saver b
  ON    a.CLIENTID = b.CLIENTID;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'Digitally Active Customers who have used CCC and spoken to an agent',
       'Monthly'
FROM   da_open_cc_esa_base a
JOIN   fact_ccc_calls c
  ON   a.CLIENTID = c.CLIENTID;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT CLIENTID),
       'Digitally Active Customers who have not used CCC and not spoken to an agent',
       'Monthly'
FROM (
  SELECT DISTINCT CLIENTID FROM da_open_cc_esa_base
  MINUS
  SELECT DISTINCT CLIENTID FROM fact_ccc_calls
);
COMMIT;

DROP TABLE da_open_cc_esa_base PURGE;
DROP TABLE base_open_cards_or_saver PURGE;
DROP TABLE dim_digital_recency PURGE;
DROP TABLE fact_ccc_calls PURGE;


/*==========================
  IVR calls (monthly)
==========================*/

DROP TABLE fact_ivr_calls PURGE;

CREATE TABLE fact_ivr_calls (
  CALL_DATE      DATE,
  ACCOUNT_NUMBER VARCHAR2(10),
  CODE           VARCHAR2(10),
  REASON         VARCHAR2(200),
  CLIENTID       VARCHAR2(14)
);

INSERT INTO fact_ivr_calls (CALL_DATE, ACCOUNT_NUMBER, CODE, REASON, CLIENTID)
SELECT  /*+ parallel(a) parallel(b) use_hash(a b) */ a.VAR1, a.VAR2, a.VAR3, a.VAR4, b.CLIENTID
FROM    src_ivr_calls a
JOIN    SRCBANK.STG_CDU_NUMBER_LOOKUP b
  ON    CAST(a.VAR2 AS VARCHAR2(14)) = b.CDU_NUMBER
WHERE   a.VAR5 IS NOT NULL
AND     a.VAR1 >= :v_month_start_dt
AND     a.VAR1 <= :v_month_end_dt;

COMMIT;


-- Pay-by-debit (PBDC) – Web vs Mobile (weekly)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.EC_SESSION_ID),
       'Card Payments by Debit – Web (wk)',
       'Weekly'
FROM   SRCBANK.STG_ECOMMERCE_MIA a,
       ( SELECT DISTINCT EC_SESSION_ID
         FROM SRCBANK.STG_ECOMMERCE_MIA
         WHERE EC_ACTION = 'MAP_START'
           AND EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
           AND EC_ACTION_DATE BETWEEN :v_week_start_dt AND :v_week_end_dt
       ) b
WHERE  a.EC_SESSION_ID = b.EC_SESSION_ID
AND    a.EC_ACTION_DATE BETWEEN :v_week_start_dt AND :v_week_end_dt
AND    a.EC_ACTION = 'MAP_SUCC';
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.EC_SESSION_ID),
       'Card Payments by Debit – Mobile (wk)',
       'Weekly'
FROM   SRCBANK.STG_ECOMMERCE_MIA a,
       ( SELECT DISTINCT EC_SESSION_ID
         FROM SRCBANK.STG_ECOMMERCE_MIA
         WHERE EC_ACTION = 'MAP_START'
           AND EC_PAGE_NAME = 'msb.sc.cc.pay_by_dc_app'
           AND EC_ACTION_DATE BETWEEN :v_week_start_dt AND :v_week_end_dt
       ) b
WHERE  a.EC_SESSION_ID = b.EC_SESSION_ID
AND    a.EC_ACTION_DATE BETWEEN :v_week_start_dt AND :v_week_end_dt
AND    a.EC_ACTION = 'MAP_SUCC';
COMMIT;


-- PBDC conversion (weekly; web)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'PBDC Journey – Starters (Web, wk)',
       'Weekly'
FROM   SRCBANK.STG_ECOMMERCE_MIA a,
       ( SELECT DISTINCT EC_SESSION_ID
         FROM SRCBANK.STG_ECOMMERCE_MIA
         WHERE EC_ACTION = 'MAP_START'
           AND EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
           AND EC_ACTION_DATE BETWEEN :v_week_start_dt AND :v_week_end_dt
       ) b
WHERE  a.EC_SESSION_ID = b.EC_SESSION_ID
AND    a.EC_ACTION_DATE BETWEEN :v_week_start_dt AND :v_week_end_dt;
COMMIT;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(DISTINCT a.CLIENTID),
       'PBDC Journey – Completions (Web, wk)',
       'Weekly'
FROM   SRCBANK.STG_ECOMMERCE_MIA a,
       ( SELECT DISTINCT EC_SESSION_ID
         FROM SRCBANK.STG_ECOMMERCE_MIA
         WHERE EC_ACTION = 'MAP_START'
           AND EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
           AND EC_ACTION_DATE BETWEEN :v_week_start_dt AND :v_week_end_dt
       ) b
WHERE  a.EC_SESSION_ID = b.EC_SESSION_ID
AND    a.EC_ACTION_DATE BETWEEN :v_week_start_dt AND :v_week_end_dt
AND    a.EC_ACTION = 'MAP_SUCC';
COMMIT;


-- IVR monthly summaries (activations & PBDC)
INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(reason) AS kpi_value, reason, 'Monthly'
FROM (
  SELECT CASE
           WHEN REASON LIKE '%IVR Activat%' THEN 'IVR – Card Activations (mo)'
           WHEN REASON LIKE '%IVR Pay%'     THEN 'IVR – PBDC Payments (mo)'
         END AS reason
  FROM   fact_ivr_calls
)
GROUP BY reason;
COMMIT;


/*==========================
  Devices used for Mobile
==========================*/

DROP TABLE fact_mobile_device_logins PURGE;

CREATE TABLE fact_mobile_device_logins AS
SELECT DISTINCT
       CLIENTID,
       SUBSTR(USER_AGENT, INSTR(USER_AGENT,';')+1, LENGTH(USER_AGENT)-INSTR(USER_AGENT,';')) AS DEVICE,
       LOAD_BUSINESS_DATE
FROM   SRCBANK.STG_MOBILE_BANK_SERVICING
WHERE  LOAD_BUSINESS_DATE >= ADD_MONTHS(TRUNC(SYSDATE,'MONTH'),-1)
AND    LOAD_BUSINESS_DATE <= NEXT_DAY(SYSDATE,'SATURDAY')-7
AND    CHANNEL_ID NOT IN ('WEB','OHI');


DROP TABLE agg_mobile_device_counts_wk PURGE;

CREATE TABLE agg_mobile_device_counts_wk AS
SELECT CLIENTID,
       COUNT(DISTINCT DEVICE) AS NO_DEVICES,
       CASE
         WHEN COUNT(DISTINCT DEVICE) = 1 THEN '1 device (wk)'
         WHEN COUNT(DISTINCT DEVICE) = 2 THEN '2 devices (wk)'
         WHEN COUNT(DISTINCT DEVICE) = 3 THEN '3 devices (wk)'
         ELSE 'More than 3 devices (wk)'
       END AS DEVICE_COUNT
FROM   fact_mobile_device_logins
WHERE  LOAD_BUSINESS_DATE BETWEEN NEXT_DAY(SYSDATE,'SUNDAY')-14 AND NEXT_DAY(SYSDATE,'SATURDAY')-7
AND    DEVICE <> 'VAM-OnBoarding'
GROUP BY CLIENTID;

INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
SELECT COUNT(NO_DEVICES), DEVICE_COUNT, 'Weekly'
FROM   agg_mobile_device_counts_wk
GROUP  BY DEVICE_COUNT
ORDER  BY DEVICE_COUNT;
COMMIT;

DROP TABLE agg_mobile_device_counts_wk PURGE;


DROP TABLE agg_mobile_device_counts_mo PURGE;

CREATE TABLE agg_mobile_device_counts_mo AS
SELECT CLIENTID,
       COUNT(DISTINCT DEVICE) AS NO_DEVICES,
       CASE
         WHEN COUNT(DISTINCT DEVICE) = 1 THEN '1 device (mo)'
         WHEN COUNT(DISTINCT DEVICE) = 2 THEN '2 devices (mo)'
         WHEN COUNT(DISTINCT DEVICE) = 3 THEN '3 devices (mo)'
         ELSE 'More than 3 devices (mo)'
       END AS DEVICE_COUNT
FROM   fact_mobile_device_logins
WHERE  LOAD_BUSINESS_DATE BETWEEN ADD_MONTHS(TRUNC(SYSDATE,'MONTH'),-1) AND TRUNC(SYSDATE,'MONTH')-1
AND    DEVICE <> 'VAM-OnBoarding'
GROUP BY CLIENTID;

DECLARE
  is_new_month BOOLEAN;
BEGIN
  is_new_month := EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) >
                  EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14)
                  OR (EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SATURDAY')-6) = 1
                  AND EXTRACT(MONTH FROM NEXT_DAY(SYSDATE,'SUNDAY')-14) = 12);
  IF is_new_month THEN
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(NO_DEVICES), DEVICE_COUNT, 'Monthly'
    FROM   agg_mobile_device_counts_mo
    GROUP  BY DEVICE_COUNT
    ORDER  BY DEVICE_COUNT;
    COMMIT;

    -- Monthly PBDC (web vs mobile)
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT a.EC_SESSION_ID),
           'Card Payments by Debit – Web (mo)',
           'Monthly'
    FROM   SRCBANK.STG_ECOMMERCE_MIA a,
           ( SELECT DISTINCT EC_SESSION_ID
             FROM SRCBANK.STG_ECOMMERCE_MIA
             WHERE EC_ACTION = 'MAP_START'
               AND EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
               AND EC_ACTION_DATE BETWEEN :v_month_start_dt AND :v_month_end_dt
           ) b
    WHERE  a.EC_SESSION_ID = b.EC_SESSION_ID
    AND    a.EC_ACTION_DATE BETWEEN :v_month_start_dt AND :v_month_end_dt
    AND    a.EC_ACTION = 'MAP_SUCC';
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT a.EC_SESSION_ID),
           'Card Payments by Debit – Mobile (mo)',
           'Monthly'
    FROM   SRCBANK.STG_ECOMMERCE_MIA a,
           ( SELECT DISTINCT EC_SESSION_ID
             FROM SRCBANK.STG_ECOMMERCE_MIA
             WHERE EC_ACTION = 'MAP_START'
               AND EC_PAGE_NAME = 'msb.sc.cc.pay_by_dc_app'
               AND EC_ACTION_DATE BETWEEN :v_month_start_dt AND :v_month_end_dt
           ) b
    WHERE  a.EC_SESSION_ID = b.EC_SESSION_ID
    AND    a.EC_ACTION_DATE BETWEEN :v_month_start_dt AND :v_month_end_dt
    AND    a.EC_ACTION = 'MAP_SUCC';
    COMMIT;

    -- Monthly PBDC conversion (web)
    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT a.CLIENTID),
           'PBDC Journey – Starters (Web, mo)',
           'Monthly'
    FROM   SRCBANK.STG_ECOMMERCE_MIA a,
           ( SELECT DISTINCT EC_SESSION_ID
             FROM SRCBANK.STG_ECOMMERCE_MIA
             WHERE EC_ACTION = 'MAP_START'
               AND EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
               AND EC_ACTION_DATE BETWEEN :v_month_start_dt AND :v_month_end_dt
           ) b
    WHERE  a.EC_SESSION_ID = b.EC_SESSION_ID
    AND    a.EC_ACTION_DATE BETWEEN :v_month_start_dt AND :v_month_end_dt;
    COMMIT;

    INSERT INTO kpi_results (kpi_value, kpi_name, kpi_freq)
    SELECT COUNT(DISTINCT a.CLIENTID),
           'PBDC Journey – Completions (Web, mo)',
           'Monthly'
    FROM   SRCBANK.STG_ECOMMERCE_MIA a,
           ( SELECT DISTINCT EC_SESSION_ID
             FROM SRCBANK.STG_ECOMMERCE_MIA
             WHERE EC_ACTION = 'MAP_START'
               AND EC_PAGE_NAME NOT IN ('msb.sc.cc.pay_by_dc_app','msm.sc.3dsChallenge','msm.sc.3dsnotification')
               AND EC_ACTION_DATE BETWEEN :v_month_start_dt AND :v_month_end_dt
           ) b
    WHERE  a.EC_SESSION_ID = b.EC_SESSION_ID
    AND    a.EC_ACTION_DATE BETWEEN :v_month_start_dt AND :v_month_end_dt
    AND    a.EC_ACTION = 'MAP_SUCC';
    COMMIT;

  END IF;
END;
/

DROP TABLE agg_mobile_device_counts_mo PURGE;
DROP TABLE fact_mobile_device_logins PURGE;
DROP TABLE src_ivr_calls PURGE;
DROP TABLE fact_ivr_calls PURGE;

-- Clean up remaining staging
-- (Keep stg_cards_open if needed by downstream demos)
-- DROP TABLE stg_cards_open PURGE;


