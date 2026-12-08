
#!/bin/bash
set -e

RG="rg-lab05-storage"
LOCATION="${1:-polandcentral}"
DEPLOY_BACKUP="${2:-false}"

az group create \
  -n "$RG" \
  -l "$LOCATION" \
  --tags environment=dev project=az104-portfolio

az deployment group create \
  -g "$RG" \
  --template-file main.bicep \
  --parameters location="$LOCATION" deployBackup="$DEPLOY_BACKUP" \
  --query properties.outputs
