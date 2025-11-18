#!/bin/bash

###########################################
# Immich User Creation Script
# Create new users for family members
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

# Generate secure random password
generate_password() {
    openssl rand -base64 16 | tr -d "=+/" | cut -c1-16
}

###########################################
# Load Configuration
###########################################

if [ ! -f "$SCRIPT_DIR/.env" ]; then
    print_error ".env file not found. Please run install-immich.sh first."
    exit 1
fi

source "$SCRIPT_DIR/.env"

IMMICH_URL="http://localhost:${IMMICH_PORT:-2283}"

###########################################
# API Authentication
###########################################

get_admin_token() {
    print_info "Authenticating as admin..."

    # Get admin credentials from .env
    local admin_email="${ADMIN_EMAIL}"
    local admin_password="${ADMIN_PASSWORD}"

    if [ -z "$admin_email" ] || [ -z "$admin_password" ]; then
        print_error "Admin credentials not found in .env file"
        read -p "Enter admin email: " admin_email
        read -s -p "Enter admin password: " admin_password
        echo ""
    fi

    # Authenticate and get access token
    local response=$(curl -s -X POST "$IMMICH_URL/api/auth/login" \
        -H "Content-Type: application/json" \
        -d "{\"email\":\"$admin_email\",\"password\":\"$admin_password\"}")

    local access_token=$(echo "$response" | grep -o '"accessToken":"[^"]*' | cut -d'"' -f4)

    if [ -z "$access_token" ]; then
        print_error "Failed to authenticate. Please check your admin credentials."
        echo "Response: $response"
        exit 1
    fi

    print_success "Authenticated successfully"
    echo "$access_token"
}

###########################################
# User Creation
###########################################

create_user() {
    local access_token="$1"
    local email="$2"
    local password="$3"
    local first_name="$4"
    local last_name="$5"
    local storage_label="$6"

    print_info "Creating user: $email..."

    # Create user via API
    local response=$(curl -s -X POST "$IMMICH_URL/api/user" \
        -H "Content-Type: application/json" \
        -H "x-api-key: $access_token" \
        -d "{
            \"email\":\"$email\",
            \"password\":\"$password\",
            \"name\":\"$first_name $last_name\",
            \"storageLabel\":\"$storage_label\"
        }")

    # Check if user was created
    local user_id=$(echo "$response" | grep -o '"id":"[^"]*' | cut -d'"' -f4)

    if [ -z "$user_id" ]; then
        # Check if user already exists
        if echo "$response" | grep -q "already exists"; then
            print_warning "User already exists: $email"
            return 1
        else
            print_error "Failed to create user: $email"
            echo "Response: $response"
            return 1
        fi
    fi

    print_success "User created successfully: $email (ID: $user_id)"
    return 0
}

###########################################
# Interactive User Creation
###########################################

interactive_create() {
    echo -e "\n${BLUE}╔═══════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║     Create New Immich User                ║${NC}"
    echo -e "${BLUE}╚═══════════════════════════════════════════╝${NC}\n"

    # Get admin token
    ACCESS_TOKEN=$(get_admin_token)

    echo ""
    print_info "Enter new user information:"
    echo ""

    # Collect user information
    read -p "Email address: " user_email
    while [[ ! "$user_email" =~ ^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; do
        print_error "Invalid email format"
        read -p "Email address: " user_email
    done

    read -p "First name: " first_name
    while [ -z "$first_name" ]; do
        print_error "First name cannot be empty"
        read -p "First name: " first_name
    done

    read -p "Last name: " last_name
    while [ -z "$last_name" ]; do
        print_error "Last name cannot be empty"
        read -p "Last name: " last_name
    done

    # Storage label (used for organizing uploaded files)
    read -p "Storage label (folder name for user's uploads) [${first_name}_${last_name}]: " storage_label
    storage_label=${storage_label:-${first_name}_${last_name}}
    # Remove spaces and special characters
    storage_label=$(echo "$storage_label" | tr '[:upper:]' '[:lower:]' | tr -cd '[:alnum:]_-')

    # Password generation
    echo ""
    read -p "Generate random password? (Y/n): " -n 1 -r
    echo ""

    if [[ $REPLY =~ ^[Nn]$ ]]; then
        read -s -p "Enter password: " user_password
        echo ""
        read -s -p "Confirm password: " user_password_confirm
        echo ""

        while [ "$user_password" != "$user_password_confirm" ]; do
            print_error "Passwords do not match"
            read -s -p "Enter password: " user_password
            echo ""
            read -s -p "Confirm password: " user_password_confirm
            echo ""
        done
    else
        user_password=$(generate_password)
        print_success "Generated random password"
    fi

    # Create the user
    echo ""
    if create_user "$ACCESS_TOKEN" "$user_email" "$user_password" "$first_name" "$last_name" "$storage_label"; then
        # Save credentials
        local creds_file="$SCRIPT_DIR/user-credentials.txt"
        cat >> "$creds_file" <<EOF

User: $first_name $last_name
Email: $user_email
Password: $user_password
Storage Label: $storage_label
Created: $(date)
---

EOF
        chmod 600 "$creds_file"

        echo ""
        print_success "User credentials:"
        echo "  Email:    $user_email"
        echo "  Password: $user_password"
        echo ""
        print_warning "Credentials saved to: $creds_file"
        print_warning "Please share these credentials securely with the user!"
        echo ""
        echo "The user can now:"
        echo "  1. Access Immich at: $IMMICH_URL"
        echo "  2. Log in with their email and password"
        echo "  3. Download the mobile app (iOS/Android)"
        echo "  4. Configure automatic photo backup"
        echo ""
    fi
}

###########################################
# Batch User Creation
###########################################

batch_create() {
    local csv_file="$1"

    if [ ! -f "$csv_file" ]; then
        print_error "CSV file not found: $csv_file"
        exit 1
    fi

    echo -e "\n${BLUE}╔═══════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║     Batch Create Users from CSV           ║${NC}"
    echo -e "${BLUE}╚═══════════════════════════════════════════╝${NC}\n"

    # Get admin token
    ACCESS_TOKEN=$(get_admin_token)

    echo ""
    print_info "Reading users from: $csv_file"
    echo ""

    # CSV format: email,first_name,last_name,password(optional)
    local line_num=0
    local created=0
    local failed=0

    while IFS=',' read -r email first_name last_name password; do
        line_num=$((line_num + 1))

        # Skip header line
        if [ $line_num -eq 1 ] && [ "$email" = "email" ]; then
            continue
        fi

        # Skip empty lines
        if [ -z "$email" ]; then
            continue
        fi

        # Generate password if not provided
        if [ -z "$password" ]; then
            password=$(generate_password)
        fi

        # Generate storage label
        storage_label=$(echo "${first_name}_${last_name}" | tr '[:upper:]' '[:lower:]' | tr -cd '[:alnum:]_-')

        # Create user
        if create_user "$ACCESS_TOKEN" "$email" "$password" "$first_name" "$last_name" "$storage_label"; then
            created=$((created + 1))

            # Save credentials
            cat >> "$SCRIPT_DIR/batch-user-credentials.txt" <<EOF
User: $first_name $last_name
Email: $email
Password: $password
Storage Label: $storage_label
---
EOF
        else
            failed=$((failed + 1))
        fi

    done < "$csv_file"

    echo ""
    print_success "Batch creation complete"
    echo "  Created: $created users"
    echo "  Failed:  $failed users"
    echo ""
    if [ $created -gt 0 ]; then
        print_warning "Credentials saved to: $SCRIPT_DIR/batch-user-credentials.txt"
    fi
}

###########################################
# List Users
###########################################

list_users() {
    print_info "Fetching users..."

    # Get admin token
    ACCESS_TOKEN=$(get_admin_token)

    # Get all users
    local response=$(curl -s -X GET "$IMMICH_URL/api/user" \
        -H "x-api-key: $ACCESS_TOKEN")

    echo ""
    echo "Current Immich Users:"
    echo "===================="
    echo "$response" | grep -o '"email":"[^"]*' | cut -d'"' -f4 | while read email; do
        echo "  - $email"
    done
    echo ""
}

###########################################
# Usage Information
###########################################

usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Create new users for Immich family photo library.

OPTIONS:
    -i, --interactive       Create user interactively (default)
    -b, --batch <csv>       Create users from CSV file
    -l, --list              List all current users
    -h, --help              Show this help message

CSV FORMAT:
    email,first_name,last_name,password(optional)

EXAMPLES:
    # Interactive user creation
    $0 -i

    # Batch create from CSV
    $0 -b users.csv

    # List existing users
    $0 -l

EOF
}

###########################################
# Main
###########################################

main() {
    # Default to interactive mode
    local mode="interactive"

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            -i|--interactive)
                mode="interactive"
                shift
                ;;
            -b|--batch)
                mode="batch"
                csv_file="$2"
                shift 2
                ;;
            -l|--list)
                mode="list"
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

    # Execute based on mode
    case $mode in
        interactive)
            interactive_create
            ;;
        batch)
            batch_create "$csv_file"
            ;;
        list)
            list_users
            ;;
    esac
}

# Run main function
main "$@"
