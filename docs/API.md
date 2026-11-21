# API v1 — development only

Requires a JWT in Authorization: Bearer TOKEN except public login and health.

| Endpoint | Access |
| --- | --- |
| GET /health | Public |
| POST /api/v1/auth/login | Public, rate-limited |
| GET /api/v1/me | Authenticated |
| GET /api/v1/patients | owner, dentist, assistant, reception |
| GET /api/v1/patients/{id} | same |
| POST /api/v1/patients | owner, dentist, reception |
| PUT /api/v1/patients/{id} | owner, dentist, reception |
| GET /api/v1/patients/{id}/visits | owner, dentist, assistant |
| POST /api/v1/visits | owner, dentist |
| GET/POST /api/v1/appointments | owner, dentist, reception |
| GET/POST /api/v1/invoices | owner, accountant, reception |
| POST /api/v1/payments | owner, accountant, reception |

Example create patient body (use only fake names):
{"operationId":"5c14b85f-0260-4858-a4f5-eb4d076212e7","name":"SYNTHETIC PATIENT","phone":null}

Example visit:
{"patientId":"patient-uuid","toothFdi":36,"note":"SYNTHETIC NOTE"}

Example payment:
{"invoiceId":"invoice-uuid","operationId":"new-uuid","amountMru":100,"method":"cash"}

Endpoints are prototypes: no full sync, page cursor, cross-clinic file exchange, or production release.
