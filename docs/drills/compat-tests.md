# Compatibility tests (2026-12-04T04:44:29Z)
## expected (written before the run)
- OLD schema (V1 only): v1 /health 200 + POST 201; v2 /health 503 + POST 500
- after expand (V3), no restarts: v1 POST 201 with first/last NULL; v2 /health 200, POST 201, all three columns filled (Ada Lovelace -> Ada|Lovelace, Madonna -> Madonna|)
## actual
-- phase A: OLD schema
PASS  A1 v1 health on old schema (got 200)
PASS  A2 v1 POST on old schema (got 201)
PASS  A3 v2 health on old schema (must refuse) (got 503)
PASS  A4 v2 POST on old schema (must fail) (got 500)
-- expand: apply V3 while both apps keep running
-- phase B: EXPANDED schema
PASS  B1 v1 POST after expand creates a row (got yes)
PASS  B2 v1 GET that row (got 200)
PASS  B3 v1 row has NULL first/last (v1 does not write them) (got |)
PASS  B4 v2 health after expand (got 200)
PASS  B5 v2 POST creates a row (got yes)
PASS  B6 v2 row has all three columns (got Ada Lovelace|Ada|Lovelace)
PASS  B7 v2 GET returns full_name (got 200)
PASS  B8 v2 single-word name (got Madonna|Madonna|)
## result: fails=0
