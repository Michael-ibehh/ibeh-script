# Automated Docker Deployment Script (deploy.sh)

This Bash script automates the setup, deployment, and configuration of a Dockerized application on a remote Linux server — complete with Docker, Docker Compose, and Nginx reverse proxy setup.

## Overview

The script performs the following key tasks:

1. Clones a GitHub repository using a Personal Access Token (PAT).

2. Validates all inputs (Git URL, branch, SSH key, IP address, etc.).

3. Connects to the remote server via SSH.

4. Installs necessary packages:
  ▪ Docker
  ▪ Docker Compose
  ▪ Nginx

5. Deploys the application container(s) (via Docker or docker-compose).

6. Configures Nginx as a reverse proxy.

7. Validates that the container and app are running correctly.

8. Logs all actions with timestamps for easy debugging.

9. Includes a cleanup mode to remove deployed files and configurations.

## Prerequisites

Before using this script, make sure you have:

▪ A Linux server ( Ubuntu ) accessible via SSH.

▪ A GitHub Personal Access Token (PAT) with repo access.

▪ Your SSH key (.pem) file for connecting to the remote server.

▪ Your repository must contain either a:
    Dockerfile, or
    docker-compose.yml

 Feature                          Description                                                           

 **Error Handling**                Uses `set -euo pipefail` and traps errors with detailed logs.         
 **Logging**                       All actions logged to `/var/log/deployment/deploy_<timestamp>.log`.   
 **Cleanup Mode**                  Run with `--cleanup` to safely remove all deployed files and configs. 
 **Secure Inputs**                 Validates repository URLs, IPs, and ports.                            
 **Automatic Environment Setup**   Installs Docker, Docker Compose, and Nginx if missing.                
 **Idempotent Design**             Safe to re-run; updates existing deployment instead of breaking it.   

## Usage
1. Make script executable
  chmod +x deploy.sh

2. Run the deployment
  ./deploy.sh

You’ll be prompted to provide:
 Prompt                     Description                                                                  

 **Git Repository URL**     The HTTPS link to your GitHub repo (e.g. `https://github.com/user/repo.git`) 
 **Personal Access Token**  Your GitHub PAT for authenticated clone                                      
 **Branch name**            Defaults to `main` if left blank                                             
 **SSH Username**           The SSH user on your remote server                                           
 **Server IP address**      IPv4 or EC2 public DNS (e.g. `ec2-xx-xx-xx-xx.compute.amazonaws.com`)        
 **SSH Key Path**           Path to your `.pem` or private key file                                      
 **Application Port**       The internal container port your app listens on                              

The script will:

▪ Clone your repo
▪ Connect to your server
▪ Install Docker & Nginx
▪ Build and run your container
▪ Configure Nginx as a reverse proxy
▪ Validate that your app is live

 **Cleanup deployment** 

To remove all containers, Nginx configs, and app files:
  ./deploy.sh --cleanup

 **Logging**

Logs are automatically written to:
  /var/log/deployment/deploy_YYYYMMDD_HHMMSS.log

## Troubleshooting
 Issue                             Possible Fix                                                          
 
 `Could not resolve host`          Ensure the Git URL does not contain duplicate `https://`              
 `Permission denied (publickey)`   Check your SSH key path and permissions (`chmod 400 key`)         
 `Container not running`           Verify your `Dockerfile` or `docker-compose.yml` setup                
 `Nginx test failed`               Inspect `/etc/nginx/sites-available/app.conf` and run `sudo nginx -t` 

👨‍🦱 Author
  **Michael Ibeh**