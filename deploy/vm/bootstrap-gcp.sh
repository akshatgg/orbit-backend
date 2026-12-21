#!/usr/bin/env bash
# One-time GCP setup for Orbit on loop-vm (project loop-akshat-9f1360), the VM it
# shares with the Loop app. Run from the repo root:
#   bash deploy/vm/bootstrap-gcp.sh
# Safe to re-run: every step skips what already exists. Secrets are generated
# here and piped straight into Secret Manager; nothing is printed or written.
#
# loop-vm itself (e2-medium, static IP loop-ip, firewall loop-allow-web for
# 80/443) belongs to Loop and is not created here.
set -euo pipefail

PROJECT=loop-akshat-9f1360
REGION=us-central1
# loop-vm runs as the project's default compute service account.
SA="435613077341-compute@developer.gserviceaccount.com"
# Orbit's own bucket. bin/backup puts the nightly database dumps under backups/.
BUCKET=gs://orbitltd-storage
G=(--project "$PROJECT" --quiet)

step() { echo; echo "==> $*"; }

step "APIs: Secret Manager"
gcloud services enable secretmanager.googleapis.com "${G[@]}"

step "image reader on the loop registry"
gcloud artifacts repositories add-iam-policy-binding loop "${G[@]}" --location "$REGION" --format=none \
  --member "serviceAccount:$SA" --role roles/artifactregistry.reader

step "secrets ORBIT_{JWT_SECRET,CRON_SECRET,POSTGRES_PASSWORD}"
for s in JWT_SECRET CRON_SECRET POSTGRES_PASSWORD; do
  id="ORBIT_$s"
  if ! gcloud secrets describe "$id" "${G[@]}" >/dev/null 2>&1; then
    openssl rand -hex 32 | tr -d '\n' \
      | gcloud secrets create "$id" "${G[@]}" --replication-policy automatic \
          --labels app=orbit --data-file=-
  fi
  # Read access on these secrets only, not project-wide.
  gcloud secrets add-iam-policy-binding "$id" "${G[@]}" --format=none \
    --member "serviceAccount:$SA" --role roles/secretmanager.secretAccessor
done

step "bucket $BUCKET (private, dumps under backups/ kept 30 days)"
if ! gcloud storage buckets describe "$BUCKET" "${G[@]}" >/dev/null 2>&1; then
  gcloud storage buckets create "$BUCKET" "${G[@]}" --location "$REGION" \
    --uniform-bucket-level-access --public-access-prevention
fi
lifecycle=$(mktemp)
cat > "$lifecycle" <<'JSON'
{"rule": [{"action": {"type": "Delete"}, "condition": {"age": 30, "matchesPrefix": ["backups/"]}}]}
JSON
gcloud storage buckets update "$BUCKET" "${G[@]}" --lifecycle-file "$lifecycle" \
  --update-labels app=orbit
rm -f "$lifecycle"
# Read/write on this bucket only, not project-wide.
gcloud storage buckets add-iam-policy-binding "$BUCKET" "${G[@]}" --format=none \
  --member "serviceAccount:$SA" --role roles/storage.objectAdmin

step "done"
