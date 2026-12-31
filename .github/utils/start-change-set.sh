#!/bin/bash
# Sourced by the listing scripts. The listing takes one change set at a time, and a restriction holds it for about 15 minutes,
# so a rejected submission is retried for up to 20. Any other error fails at once.

start_change_set() {
    local attempt=1 attempts="${CHANGE_SET_ATTEMPTS:-40}" delay="${CHANGE_SET_RETRY_SECONDS:-30}" output errors
    errors=$(mktemp)

    until output=$(aws marketplace-catalog start-change-set "$@" 2> "${errors}"); do
        if ! grep -q 'ResourceInUseException' "${errors}" || [ "${attempt}" -ge "${attempts}" ]; then
            cat "${errors}" >&2
            rm -f "${errors}"
            return 1
        fi
        echo "Another change set holds the listing; retry ${attempt}/${attempts} in ${delay}s." >&2
        attempt=$((attempt + 1))
        sleep "${delay}"
    done

    rm -f "${errors}"
    printf '%s\n' "${output}"
}
