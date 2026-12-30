#!/bin/sh
# Sets up the email alert for when server errors jump. Safe to run again: it keeps what's there.
#   monitoring/setup.sh you@example.com
# Needs gcloud, signed in as an owner of the Firebase project (gcloud auth login). The address is
# typed here and lives only in Google Cloud, never in this repo. No gcloud: README, "Logs".
set -eu
cd "$(dirname "$0")/.."
email="${1:?Usage: monitoring/setup.sh you@example.com}"
project=arthouse-571c6
name="Arthouse: server errors jumped"

gcloud services enable monitoring.googleapis.com --project "$project"
channel="$(gcloud beta monitoring channels list --project "$project" --filter="type=email AND labels.email_address=$email" --format='value(name)' --limit=1)"
if [ -z "$channel" ]; then
  channel="$(gcloud beta monitoring channels create --project "$project" --type=email --display-name="Arthouse alerts" --channel-labels="email_address=$email" --format='value(name)')"
fi
policy="$(gcloud monitoring policies list --project "$project" --filter="displayName=\"$name\"" --format='value(name)' --limit=1)"
if [ -z "$policy" ]; then
  gcloud monitoring policies create --project "$project" --policy-from-file=monitoring/errors-jump.json --notification-channels="$channel"
  echo "Made. An email goes out when 5 or more calls to one function fail within 10 minutes."
else
  echo "Already there: $policy"
fi
