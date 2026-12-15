#!/bin/bash

set -Eeuo pipefail

APP_NAME="ticket-api"
APP_ENV="development"
APP_PORT="8000"

SERVICE_USER="appuser"
DIRECTORY_MODE="750"
ENV_FILE_MODE="640"

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$PROJECT_DIR/app"
LOG_DIR="$PROJECT_DIR/logs"
CONFIG_DIR="$PROJECT_DIR/config"
ENV_FILE="$CONFIG_DIR/app.env"
OUTPUT_DIR="$PROJECT_DIR/output"
EXECUTION_LOG="$OUTPUT_DIR/execution.log"

CHECK_ONLY="no"
FAILED_CHECKS=0


log() {
    local level="$1"
    local message="$2"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $message" | tee -a "$EXECUTION_LOG"
}


fail() {
    log "ERROR" "$1"
    log "ERROR" "Setup stopped. Fix the problem above and run the script again."
    exit 1
}


check_root() {
    if [ "$EUID" -ne 0 ]; then
        echo "ERROR: This script must be run as root. Try: sudo $0"
        exit 1
    fi
}


check_required_commands() {
    for command_name in id useradd runuser mkdir chown chmod cat stat grep date tee; do
        if ! command -v "$command_name" > /dev/null 2>&1; then
            echo "ERROR: Required command not found: $command_name"
            exit 1
        fi
    done
}


prepare_log_file() {
    mkdir -p "$OUTPUT_DIR"
}


create_service_user() {
    log "INFO" "Step 2: Creating service user '$SERVICE_USER'"
    if id "$SERVICE_USER" > /dev/null 2>&1; then
        log "INFO" "User '$SERVICE_USER' already exists. Nothing to do."
    else
        useradd --system --user-group --no-create-home --shell /usr/sbin/nologin "$SERVICE_USER" \
            || fail "Could not create user '$SERVICE_USER'"
        log "INFO" "Created system user '$SERVICE_USER' (no home folder, no login shell, no sudo rights)"
    fi
}


create_directories() {
    log "INFO" "Step 3: Creating application, log and config directories"
    for directory in "$APP_DIR" "$LOG_DIR" "$CONFIG_DIR"; do
        mkdir -p "$directory" || fail "Could not create directory: $directory"
        log "INFO" "Directory ready: $directory"
    done
}


configure_permissions() {
    log "INFO" "Step 4: Setting ownership and permissions"
    for directory in "$APP_DIR" "$LOG_DIR"; do
        chown -R "$SERVICE_USER:$SERVICE_USER" "$directory" || fail "Could not change the owner of $directory"
        chmod "$DIRECTORY_MODE" "$directory" || fail "Could not change the permissions of $directory"
        log "INFO" "$directory -> owner $SERVICE_USER:$SERVICE_USER, mode $DIRECTORY_MODE"
    done
}


create_env_file() {
    log "INFO" "Step 5: Configuring environment file"
    if [ -f "$ENV_FILE" ]; then
        log "INFO" "Environment file already exists. Keeping its current values: $ENV_FILE"
    else
        cat > "$ENV_FILE" <<EOF || fail "Could not create $ENV_FILE"
APP_NAME="$APP_NAME"
APP_ENV="$APP_ENV"
APP_PORT="$APP_PORT"
EOF
        log "INFO" "Created environment file: $ENV_FILE"
    fi
    chown "root:$SERVICE_USER" "$ENV_FILE" || fail "Could not change the owner of $ENV_FILE"
    chmod "$ENV_FILE_MODE" "$ENV_FILE" || fail "Could not change the permissions of $ENV_FILE"
    log "INFO" "$ENV_FILE -> owner root:$SERVICE_USER, mode $ENV_FILE_MODE"
}


check_passed() {
    log "PASS" "$1"
}


check_failed() {
    log "FAIL" "$1"
    FAILED_CHECKS=$((FAILED_CHECKS + 1))
}


check_permissions() {
    local path="$1"
    local expected_mode="$2"
    local expected_owner="$3"
    local actual_mode
    local actual_owner
    actual_mode="$(stat -c '%a' "$path")"
    actual_owner="$(stat -c '%U:%G' "$path")"
    if [ "$actual_mode" = "$expected_mode" ] && [ "$actual_owner" = "$expected_owner" ]; then
        check_passed "$path has mode $actual_mode and owner $actual_owner"
    else
        check_failed "$path has mode $actual_mode and owner $actual_owner (expected $expected_mode and $expected_owner)"
    fi
}


run_health_check() {
    log "INFO" "Step 6: Running health check"
    FAILED_CHECKS=0

    if id "$SERVICE_USER" > /dev/null 2>&1; then
        check_passed "Service user exists: $SERVICE_USER"
    else
        check_failed "Service user is missing: $SERVICE_USER"
    fi

    if [ -d "$APP_DIR" ]; then
        check_passed "Application directory exists: $APP_DIR"
        check_permissions "$APP_DIR" "$DIRECTORY_MODE" "$SERVICE_USER:$SERVICE_USER"
        if runuser -u "$SERVICE_USER" -- test -x "$APP_DIR" 2> /dev/null; then
            check_passed "$SERVICE_USER can open the application directory"
        else
            check_failed "$SERVICE_USER cannot open $APP_DIR. Check this folder and its parent folders (see README)"
        fi
    else
        check_failed "Application directory is missing: $APP_DIR"
    fi

    if [ -d "$LOG_DIR" ]; then
        check_passed "Log directory exists: $LOG_DIR"
        check_permissions "$LOG_DIR" "$DIRECTORY_MODE" "$SERVICE_USER:$SERVICE_USER"
    else
        check_failed "Log directory is missing: $LOG_DIR"
    fi

    if [ -f "$ENV_FILE" ]; then
        check_passed "Environment file exists: $ENV_FILE"
        check_permissions "$ENV_FILE" "$ENV_FILE_MODE" "root:$SERVICE_USER"
        for variable_name in APP_NAME APP_ENV APP_PORT; do
            if grep -Eq "^${variable_name}=\"?[^\"]+" "$ENV_FILE"; then
                check_passed "Environment variable is set: $variable_name"
            else
                check_failed "Environment variable is missing or empty: $variable_name"
            fi
        done
    else
        check_failed "Environment file is missing: $ENV_FILE"
    fi

    if [ "$FAILED_CHECKS" -eq 0 ]; then
        log "INFO" "HEALTH CHECK PASSED: all checks are OK"
    else
        log "ERROR" "HEALTH CHECK FAILED: $FAILED_CHECKS problem(s) found"
        exit 1
    fi
}


if [ "$#" -gt 0 ]; then
    if [ "$1" = "--check" ]; then
        CHECK_ONLY="yes"
    else
        echo "Usage: sudo $0 [--check]"
        exit 1
    fi
fi

echo "=================================================="
echo " Server Setup & Health Check: $APP_NAME"
echo "=================================================="

check_root
check_required_commands
prepare_log_file
trap 'log "ERROR" "Unexpected error on line $LINENO. Setup stopped."' ERR

if [ "$CHECK_ONLY" = "yes" ]; then
    log "INFO" "========== Health check only (no changes will be made) =========="
    run_health_check
    exit 0
fi

log "INFO" "========== Setup started: $APP_NAME ($APP_ENV, port $APP_PORT) =========="
log "INFO" "Step 1: Running as root and all required commands are available"
create_service_user
create_directories
configure_permissions
create_env_file
run_health_check
log "INFO" "========== Setup finished successfully =========="
