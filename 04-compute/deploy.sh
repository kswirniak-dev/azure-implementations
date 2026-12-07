
#!/bin/bash
set -e

RG="rg-lab04-compute"
LOCATION="${1:-swedencentral}"
VM_SIZE="${2:-Standard_D2als_v6}"

az group create \
  -n "$RG" \
  -l "$LOCATION" \
  --tags environment=dev project=az104-portfolio

az deployment group create \
  -g "$RG" \
  --template-file main.bicep \
  --parameters location="$LOCATION" vmSize="$VM_SIZE" \
  --query properties.outputs

