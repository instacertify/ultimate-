# Instacertify

Custom Frappe app for Instacertify Labs Private Limited. It runs beside ERPNext v16.63.0 on Frappe v16.63.0. Zoho Books remains the accounting system.

The amended development plan is `docs/instacertify-development-master-plan.md`.

Stage 1 contains the app skeleton, service masters, roles, a Desk workspace, and structural tests. It does not contain CRM, quotations, laboratories, projects, or a Zoho client.

This repository branch does not contain the QA recovery scripts. Those stay on their own pull requests.

## Checks in this workspace

Structural tests run without a Frappe site:

```bash
python -m unittest discover -s instacertify/tests -v
```

GitHub Actions runs that command on Python 3.14, the app minimum. A machine that only has an older interpreter can run the same files locally. That local run is not a second supported version.

Installing the app needs a bench with Python 3.14 or newer. That install has not been run here.

```bash
cd $PATH_TO_YOUR_BENCH
bench get-app $URL_OF_THIS_REPO --branch cursor/instacertify-app-skeleton-c47d
bench --site <site> install-app instacertify
```

## License

Proprietary. See `license.txt`.
