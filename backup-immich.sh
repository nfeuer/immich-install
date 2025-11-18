#!/bin/bash

###########################################
# Immich Backup Script
# Backs up database, configuration, and optionally photos
###########################################

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

###########################################
# Helper Functions
###########################################

print_header() {
    echo -e "\n${BLUE}================================${NC}"
    echo -e "${BLUE}$1${NC}"
    echo -e "${BLUE}================================${NC}\n"
}

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

print_error() {
    echo -e "${RED}✗ $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}⚠ $1${NC}"
}

print_info() {
    echo -e "${BLUE}ℹ $1${NC}"
}

###########################################
# Load Configuration
###########################################

if [ ! -f "$SCRIPT_DIR/.env" ]; then
    print_error ".env file not found. Please run install-immich.sh first."
    exit 1
fi

source "$SCRIPT_DIR/.env"

# Backup settings
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
DB_BACKUP_DIR="${DB_BACKUP_LOCATION:-/mnt/storage/immich/backups/database}"
CONFIG_BACKUP_DIR="${CONFIG_BACKUP_LOCATION:-/mnt/storage/immich/backups/config}"
RETENTION_DAYS="${DB_BACKUP_RETENTION:-7}"

###########################################
# Check Docker Status
###########################################

check_docker() {
    if ! docker ps | grep -q immich_postgres; then
        print_error "Immich PostgreSQL container is not running"
        exit 1
    fi
}

###########################################
# Database Backup
###########################################

backup_database() {
    print_header "Backing Up Database"

    # Create backup directory if it doesn't exist
    mkdir -p "$DB_BACKUP_DIR"

    local backup_file="$DB_BACKUP_DIR/immich_db_${TIMESTAMP}.sql.gz"
    local backup_file_custom="$DB_BACKUP_DIR/immich_db_${TIMESTAMP}.dump"

    print_info "Creating database backup..."

    # SQL dump (gzipped)
    docker exec -t immich_postgres pg_dump \
        -U "${DB_USERNAME}" \
        -d "${DB_DATABASE_NAME}" \
        --clean \
        --if-exists \
        --create \
        | gzip > "$backup_file"

    if [ -f "$backup_file" ]; then
        local size=$(du -h "$backup_file" | cut -f1)
        print_success "SQL backup created: $backup_file ($size)"
    else
        print_error "Failed to create SQL backup"
        return 1
    fi

    # Custom format dump (better for large databases)
    print_info "Creating custom format backup..."
    docker exec -t immich_postgres pg_dump \
        -U "${DB_USERNAME}" \
        -d "${DB_DATABASE_NAME}" \
        -F c \
        -f "/tmp/backup.dump"

    docker cp "immich_postgres:/tmp/backup.dump" "$backup_file_custom"
    docker exec immich_postgres rm /tmp/backup.dump

    if [ -f "$backup_file_custom" ]; then
        local size=$(du -h "$backup_file_custom" | cut -f1)
        print_success "Custom backup created: $backup_file_custom ($size)"
    else
        print_warning "Failed to create custom format backup"
    fi

    # Create a "latest" symlink
    ln -sf "$(basename "$backup_file")" "$DB_BACKUP_DIR/immich_db_latest.sql.gz"
    ln -sf "$(basename "$backup_file_custom")" "$DB_BACKUP_DIR/immich_db_latest.dump"

    print_success "Database backup completed"
    echo ""
}

###########################################
# Configuration Backup
###########################################

backup_configuration() {
    print_header "Backing Up Configuration"

    # Create backup directory if it doesn't exist
    mkdir -p "$CONFIG_BACKUP_DIR"

    local config_backup="$CONFIG_BACKUP_DIR/immich_config_${TIMESTAMP}.tar.gz"

    print_info "Creating configuration backup..."

    # Files to backup
    local files_to_backup=(
        "$SCRIPT_DIR/.env"
        "$SCRIPT_DIR/docker-compose.yml"
    )

    # Optional files
    if [ -f "$SCRIPT_DIR/.credentials" ]; then
        files_to_backup+=("$SCRIPT_DIR/.credentials")
    fi
    if [ -f "$SCRIPT_DIR/user-credentials.txt" ]; then
        files_to_backup+=("$SCRIPT_DIR/user-credentials.txt")
    fi

    # Create tar archive
    tar -czf "$config_backup" -C "$SCRIPT_DIR" \
        $(for file in "${files_to_backup[@]}"; do echo "$(basename "$file")"; done) 2>/dev/null || true

    if [ -f "$config_backup" ]; then
        local size=$(du -h "$config_backup" | cut -f1)
        print_success "Configuration backup created: $config_backup ($size)"

        # Create a "latest" symlink
        ln -sf "$(basename "$config_backup")" "$CONFIG_BACKUP_DIR/immich_config_latest.tar.gz"
    else
        print_error "Failed to create configuration backup"
        return 1
    fi

    print_success "Configuration backup completed"
    echo ""
}

###########################################
# Docker Volume Backup
###########################################

backup_docker_volumes() {
    print_header "Backing Up Docker Volumes"

    local volume_backup="$CONFIG_BACKUP_DIR/immich_volumes_${TIMESTAMP}.tar.gz"

    print_info "Backing up model cache volume..."

    # Backup model cache volume
    docker run --rm \
        -v immich_model_cache:/volume \
        -v "$CONFIG_BACKUP_DIR":/backup \
        alpine tar -czf "/backup/$(basename "$volume_backup")" -C /volume .

    if [ -f "$volume_backup" ]; then
        local size=$(du -h "$volume_backup" | cut -f1)
        print_success "Volume backup created: $volume_backup ($size)"

        # Create a "latest" symlink
        ln -sf "$(basename "$volume_backup")" "$CONFIG_BACKUP_DIR/immich_volumes_latest.tar.gz"
    else
        print_warning "Failed to create volume backup"
    fi

    echo ""
}

###########################################
# Photo Library Information
###########################################

library_info() {
    print_header "Photo Library Information"

    print_info "Photo library location: ${UPLOAD_LOCATION}"

    if [ -d "${UPLOAD_LOCATION}" ]; then
        local size=$(du -sh "${UPLOAD_LOCATION}" 2>/dev/null | cut -f1 || echo "Unknown")
        local count=$(find "${UPLOAD_LOCATION}" -type f 2>/dev/null | wc -l || echo "Unknown")

        echo "  Total size:  $size"
        echo "  File count:  $count"
        echo ""

        print_warning "Photo library backup is NOT included in this script"
        print_info "Recommended: Use your existing backup solution for ${UPLOAD_LOCATION}"
        print_info "Consider: rsync, restic, borg, or duplicati for photo backups"
    else
        print_warning "Photo library directory not found: ${UPLOAD_LOCATION}"
    fi

    echo ""
}

###########################################
# Cleanup Old Backups
###########################################

cleanup_old_backups() {
    print_header "Cleaning Up Old Backups"

    print_info "Retention period: $RETENTION_DAYS days"

    # Database backups
    local deleted_db=0
    while IFS= read -r -d '' file; do
        rm -f "$file"
        deleted_db=$((deleted_db + 1))
    done < <(find "$DB_BACKUP_DIR" -name "immich_db_*.sql.gz" -type f -mtime +$RETENTION_DAYS -print0 2>/dev/null)

    while IFS= read -r -d '' file; do
        rm -f "$file"
        deleted_db=$((deleted_db + 1))
    done < <(find "$DB_BACKUP_DIR" -name "immich_db_*.dump" -type f -mtime +$RETENTION_DAYS -print0 2>/dev/null)

    # Configuration backups
    local deleted_config=0
    while IFS= read -r -d '' file; do
        rm -f "$file"
        deleted_config=$((deleted_config + 1))
    done < <(find "$CONFIG_BACKUP_DIR" -name "immich_config_*.tar.gz" -type f -mtime +$RETENTION_DAYS -print0 2>/dev/null)

    while IFS= read -r -d '' file; do
        rm -f "$file"
        deleted_config=$((deleted_config + 1))
    done < <(find "$CONFIG_BACKUP_DIR" -name "immich_volumes_*.tar.gz" -type f -mtime +$RETENTION_DAYS -print0 2>/dev/null)

    if [ $deleted_db -gt 0 ] || [ $deleted_config -gt 0 ]; then
        print_success "Deleted $deleted_db old database backups"
        print_success "Deleted $deleted_config old configuration backups"
    else
        print_info "No old backups to delete"
    fi

    echo ""
}

###########################################
# Backup Summary
###########################################

backup_summary() {
    print_header "Backup Summary"

    echo "Backup completed at: $(date)"
    echo ""
    echo "Backup locations:"
    echo "  Database:      $DB_BACKUP_DIR"
    echo "  Configuration: $CONFIG_BACKUP_DIR"
    echo ""

    # List recent backups
    echo "Recent backups:"
    echo "  Database (SQL):"
    ls -lh "$DB_BACKUP_DIR"/immich_db_*.sql.gz 2>/dev/null | tail -5 | awk '{print "    " $9 " (" $5 ")"}'

    echo "  Database (Custom):"
    ls -lh "$DB_BACKUP_DIR"/immich_db_*.dump 2>/dev/null | tail -5 | awk '{print "    " $9 " (" $5 ")"}'

    echo "  Configuration:"
    ls -lh "$CONFIG_BACKUP_DIR"/immich_config_*.tar.gz 2>/dev/null | tail -5 | awk '{print "    " $9 " (" $5 ")"}'

    echo ""
    print_success "Backup completed successfully!"
}

###########################################
# Usage
###########################################

usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Backup Immich database and configuration.

OPTIONS:
    -d, --database-only     Backup database only
    -c, --config-only       Backup configuration only
    -v, --include-volumes   Include Docker volumes in backup
    -n, --no-cleanup        Skip cleanup of old backups
    -h, --help              Show this help message

EXAMPLES:
    # Full backup with cleanup
    $0

    # Database only
    $0 --database-only

    # Backup everything including volumes
    $0 --include-volumes

    # Backup without cleanup
    $0 --no-cleanup

SCHEDULED BACKUPS:
    Add to crontab for daily backups at 2 AM:
    0 2 * * * $SCRIPT_DIR/backup-immich.sh >> $SCRIPT_DIR/backup.log 2>&1

EOF
}

###########################################
# Main
###########################################

main() {
    local backup_db=true
    local backup_config=true
    local backup_volumes=false
    local cleanup=true

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            -d|--database-only)
                backup_config=false
                shift
                ;;
            -c|--config-only)
                backup_db=false
                shift
                ;;
            -v|--include-volumes)
                backup_volumes=true
                shift
                ;;
            -n|--no-cleanup)
                cleanup=false
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                print_error "Unknown option: $1"
                usage
                exit 1
                ;;
        esac
    done

    echo -e "${BLUE}"
    cat << "EOF"
╔═══════════════════════════════════════════╗
║     IMMICH BACKUP SCRIPT                  ║
╚═══════════════════════════════════════════╝
EOF
    echo -e "${NC}"

    check_docker

    # Perform backups
    if [ "$backup_db" = true ]; then
        backup_database
    fi

    if [ "$backup_config" = true ]; then
        backup_configuration
    fi

    if [ "$backup_volumes" = true ]; then
        backup_docker_volumes
    fi

    # Show library info
    library_info

    # Cleanup old backups
    if [ "$cleanup" = true ]; then
        cleanup_old_backups
    fi

    # Show summary
    backup_summary
}

# Run main function
main "$@"
