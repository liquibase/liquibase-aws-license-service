#!/bin/bash
set -euo pipefail

# Restricts every public release version older than the newest public one, so the listing offers only the latest (TECHOPS-501).
# Restriction cannot be undone. DRY_RUN=true (the default) only prints what would be restricted.
# Only titles of the form X.Y.Z are considered; test-, qa- and hand-made titles are left alone.

: "${PRODUCT_ID:?PRODUCT_ID environment variable is required}"
: "${AWS_REGION:?AWS_REGION environment variable is required}"
DRY_RUN="${DRY_RUN:-true}"

ENTITY=$(aws marketplace-catalog describe-entity \
    --catalog AWSMarketplace \
    --entity-id "${PRODUCT_ID}" \
    --region "${AWS_REGION}" \
    --query DetailsDocument \
    --output json)

PUBLIC=$(jq -c '[.Versions[]
    | select(.VersionTitle | test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))
    | {title: .VersionTitle, ids: [(.DeliveryOptions // [])[] | select(.Visibility == "Public") | .Id]}
    | select(.ids != [])]
    | sort_by(.title | split(".") | map(tonumber))' <<< "${ENTITY}")

if [ "$(jq 'length' <<< "${PUBLIC}")" -lt 2 ]; then
    echo "No older public release version to restrict."
    exit 0
fi

LATEST=$(jq -r '.[-1].title' <<< "${PUBLIC}")
OLDER=$(jq -r '.[:-1] | map(.title) | join(", ")' <<< "${PUBLIC}")
IDS=$(jq -c '.[:-1] | map(.ids[])' <<< "${PUBLIC}")

echo "Keeping ${LATEST} public."
echo "Restricting: ${OLDER}"

if [ "${DRY_RUN}" != "false" ]; then
    echo "Dry run: nothing submitted."
    exit 0
fi

# The marketplace allows one change set per product at a time, and a release in flight goes first.
IN_PROGRESS=$(aws marketplace-catalog list-change-sets \
    --catalog AWSMarketplace \
    --region "${AWS_REGION}" \
    --filter-list '[{"Name":"EntityId","ValueList":["'"${PRODUCT_ID}"'"]},{"Name":"Status","ValueList":["PREPARING","APPLYING"]}]' \
    --query 'length(ChangeSetSummaryList)' \
    --output text)

if [ "${IN_PROGRESS}" != "0" ]; then
    echo "A change set is in progress on ${PRODUCT_ID}; leaving the listing alone until the next run."
    exit 0
fi

CHANGE_SET=$(jq -cn --arg product "${PRODUCT_ID}" --argjson ids "${IDS}" '[{
    ChangeType: "RestrictDeliveryOptions",
    Entity: {Identifier: $product, Type: "ContainerProduct@1.0"},
    Details: ({DeliveryOptionIds: $ids} | tostring)
}]')

# A release can start between the check above and this call.
source "$(dirname "$0")/start-change-set.sh"
CHANGE_SET_ID=$(start_change_set \
    --catalog AWSMarketplace \
    --region "${AWS_REGION}" \
    --change-set "${CHANGE_SET}" \
    --query ChangeSetId \
    --output text)

echo "Submitted change set ${CHANGE_SET_ID}."
