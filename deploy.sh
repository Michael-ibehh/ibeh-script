#!/bin/bash

# deploy.sh: Automates setup, deployment, and configuration of a Dockerized application on a remote Linux server.

# Exit on error, undefined variables, or pipeline failures
set -euo pipefail

# Constants
LOG_DIR="/var/log/deployment"
LOG_FILE="$LOG_DIR/deploy_$(date +%Y%m%d_%H%M%S).log"
DEFAULT_BRANCH="main"
SSH_TIMEOUT=5
NGINX_CONF="/etc/nginx/sites-available/app.conf"
NGINX_CONF_ENABLED="/etc/nginx/sites-enabled/app.conf"

# Ensure log directory exists
mkdir -p "$LOG_DIR"

# Logging function
log() {
    local level="$1"
    local message="$2"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $message" | tee -a "$LOG_FILE"
}

# Error handling function
handle_error() {
    local exit_code=$?
    local line_number=$1
    log "ERROR" "Script failed at line $line_number with exit code $exit_code"
    exit $exit_code
}

# Trap errors and log them
trap 'handle_error $LINENO' ERR

# Cleanup function for --cleanup flag
cleanup() {
    log "INFO" "Starting cleanup on remote server $SERVER_IP"
    ssh -i "$SSH_KEY" "$SSH_USER@$SERVER_IP" << 'EOF'
        set -e
        # Stop and remove containers
        if [ -d "/app" ]; then
            cd /app
            if command -v docker-compose >/dev/null 2>&1; then
                docker-compose down 2>/dev/null || true
            else
                docker stop app-container 2>/dev/null || true
                docker rm app-container 2>/dev/null || true
            fi
            rm -rf /app
        fi
        # Remove Nginx config
        rm -f /etc/nginx/sites-available/app.conf /etc/nginx/sites-enabled/app.conf
        systemctl reload nginx 2>/dev/null || true
        exit 0
EOF
    log "INFO" "Cleanup completed successfully"
    exit 0
}

# Check if --cleanup flag is provided
if [ "${1:-}" = "--cleanup" ]; then
    cleanup
fi

# Step 1: Collect and validate user input
log "INFO" "Collecting user input"
read -p "Enter Git Repository URL (HTTPS): " GIT_URL
if [[ ! "$GIT_URL" =~ ^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+(\.git)?$ ]]; then
    log "ERROR" "Invalid GitHub repository URL (expected format: https://github.com/user/repo or .git)"
    exit 1

fi

read -p "Enter Personal Access Token: " PAT
if [ -z "$PAT" ]; then
    log "ERROR" "Personal Access Token is required"
    exit 1
fi

read -p "Enter branch name (default: $DEFAULT_BRANCH): " BRANCH
BRANCH=${BRANCH:-$DEFAULT_BRANCH}

read -p "Enter SSH Username: " SSH_USER
if [ -z "$SSH_USER" ]; then
    log "ERROR" "SSH Username is required"
    exit 1
fi

read -p "Enter Server IP address: " SERVER_IP
if [[ ! "$SERVER_IP" =~ ^([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|[a-zA-Z0-9.-]+\.amazonaws\.com)$ ]]; then
    log "ERROR" "Invalid server address format (must be IP or EC2 hostname)"
    exit 1
fi


read -p "Enter SSH key path: " SSH_KEY
if [ ! -f "$SSH_KEY" ]; then
    log "ERROR" "SSH key not found at $SSH_KEY"
    exit 1
fi

read -p "Enter application port (internal container port): " APP_PORT
if ! [[ "$APP_PORT" =~ ^[0-9]+$ ]] || [ "$APP_PORT" -lt 1 ] || [ "$APP_PORT" -gt 65535 ]; then
    log "ERROR" "Invalid port number"
    exit 1
fi

# Step 2: Clone the repository
log "INFO" "Cloning repository $GIT_URL"
REPO_NAME=$(basename "$GIT_URL" .git)
if [ -d "$REPO_NAME" ]; then
    log "INFO" "Repository already exists, pulling latest changes"
    cd "$REPO_NAME"
    git fetch origin
    git checkout "$BRANCH"
    git pull origin "$BRANCH"
    cd ..
else
    CLEAN_URL="${GIT_URL#https://}"
    git clone -b "$BRANCH" "https://$PAT@$CLEAN_URL"
fi

# Step 3: Navigate into cloned directory and verify Dockerfile/docker-compose.yml
log "INFO" "Navigating to repository directory $REPO_NAME"
cd "$REPO_NAME"
if [ ! -f "Dockerfile" ] && [ ! -f "docker-compose.yml" ]; then
    log "ERROR" "No Dockerfile or docker-compose.yml found in $REPO_NAME"
    exit 1
fi
log "INFO" "Found Docker configuration files"

# Step 4: Test SSH connectivity
log "INFO" "Testing SSH connectivity to $SERVER_IP"
if ! ssh -i "$SSH_KEY" -o ConnectTimeout="$SSH_TIMEOUT" "$SSH_USER@$SERVER_IP" "exit 0"; then
    log "ERROR" "Failed to connect to $SERVER_IP via SSH"
    exit 1
fi
log "INFO" "SSH connection successful"

# Step 5: Prepare remote environment
log "INFO" "Preparing remote environment on $SERVER_IP"
ssh -i "$SSH_KEY" "$SSH_USER@$SERVER_IP" << 'EOF'
    set -e
    log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] $1"; }
    
    # Update system packages
    log "Updating system packages"
    sudo apt-get update && sudo apt-get upgrade -y

    # Install Docker if not present
    if ! command -v docker >/dev/null 2>&1; then
        log "Installing Docker"
        sudo apt-get install -y docker.io
        sudo systemctl enable docker
        sudo systemctl start docker
    fi

    # Install Docker Compose if not present
    if ! command -v docker-compose >/dev/null 2>&1; then
        log "Installing Docker Compose"
        sudo apt-get install -y docker-compose
    fi

    # Install Nginx if not present
    if ! command -v nginx >/dev/null 2>&1; then
        log "Installing Nginx"
        sudo apt-get install -y nginx
        sudo systemctl enable nginx
        sudo systemctl start nginx
    fi

    # Add user to Docker group
    if ! groups | grep -q docker; then
        log "Adding $USER to docker group"
        sudo usermod -aG docker "$USER"
    fi

    # Log versions
    log "Docker version: $(docker --version)"
    log "Docker Compose version: $(docker-compose --version)"
    log "Nginx version: $(nginx -v 2>&1)"
EOF
log "INFO" "Remote environment preparation completed"

# Step 6: Deploy Dockerized application
log "INFO" "Deploying application to $SERVER_IP"
# Transfer project files

# Deploy application on remote server
ssh -i "$SSH_KEY" -o StrictHostKeyChecking=no "$SSH_USER@$SERVER_IP" \
"sudo mkdir -p /app && sudo chown $SSH_USER:$SSH_USER /app"
scp -i "$SSH_KEY" -r . "$SSH_USER@$SERVER_IP:/app"

ssh -i "$SSH_KEY" "$SSH_USER@$SERVER_IP" << EOF
    set -e
    log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] \$1"; }
    
    # Navigate to project directory
    cd /app

    # Stop and remove existing containers
    if [ -f "docker-compose.yml" ]; then
        log "Stopping existing docker-compose services"
        docker-compose down 2>/dev/null || true
        log "Starting docker-compose services"
        docker-compose up -d
    else
        log "Stopping existing container"
        docker stop app-container 2>/dev/null || true
        docker rm app-container 2>/dev/null || true
        log "Building and running Docker container"
        docker build -t app-image .
        docker run -d --name app-container -p $APP_PORT:$APP_PORT app-image
    fi

    # Validate container health
    sleep 5
    if ! docker ps | grep -q app-container; then
        log "ERROR: Container is not running"
        exit 1
    fi
    log "Container is running: $(docker ps -f name=app-container)"
EOF
log "INFO" "Application deployed successfully"

# Step 7: Configure Nginx as reverse proxy
log "INFO" "Configuring Nginx on $SERVER_IP"
ssh -i "$SSH_KEY" "$SSH_USER@$SERVER_IP" << EOF
    set -e
    log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] \$1"; }

    # Create Nginx configuration
    sudo bash -c "cat > $NGINX_CONF" << 'NGINX'
server {
    listen 80;
    server_name _;
    location / {
        proxy_pass http://localhost:$APP_PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINX

    # Create symlink if it doesn't exist
    if [ ! -L "$NGINX_CONF_ENABLED" ]; then
        sudo ln -sf "$NGINX_CONF" "$NGINX_CONF_ENABLED"
    fi

    # Test Nginx configuration
    if ! sudo nginx -t; then
        log "ERROR: Nginx configuration test failed"
        exit 1
    fi

    # Reload Nginx
    sudo systemctl reload nginx
    log "Nginx configuration reloaded"
EOF
log "INFO" "Nginx configuration completed"

# Step 8: Validate deployment
log "INFO" "Validating deployment"
ssh -i "$SSH_KEY" "$SSH_USER@$SERVER_IP" << 'EOF'
    set -e
    log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] $1"; }

    # Check Docker service
    if ! systemctl is-active --quiet docker; then
        log "ERROR: Docker service is not running"
        exit 1
    fi

    # Check container status
    if ! docker ps | grep -q app-container; then
        log "ERROR: Application container is not running"
        exit 1
    fi

    # Test application endpoint
    if ! curl -s -o /dev/null -w "%{http_code}" "http://localhost" | grep -q 200; then
        log "ERROR: Application endpoint is not accessible"
        exit 1
    fi

    log "Deployment validation successful"
EOF
log "INFO" "Deployment validated successfully"

# Step 9: Final logging
log "INFO" "Deployment completed successfully"
exit 0