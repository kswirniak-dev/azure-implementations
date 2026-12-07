# 04 – Compute with High Availability

## Goal

Deploy a scalable, zone-resilient HTTP frontend using Azure
Virtual Machine Scale Sets, Standard Load Balancer,
CPU-based autoscaling and cloud-init.

## Architecture

- Virtual Network and subnet protected by an NSG.
- Standard Load Balancer with a zone-redundant public IP.
- HTTP load balancing rule and health probe on port 80.
- Explicit outbound SNAT for internet connectivity.
- Uniform VM Scale Set configured for availability zones 1–3.
- Ubuntu 24.04 with nginx installed through cloud-init.
- Autoscaling between 2 and 4 instances.

## Prerequisites

- Azure subscription with sufficient regional and VM family quotas.
- Azure CLI and Bicep.
- Bash or Git Bash.
- Authenticated Azure CLI session.

## Deployment

Deploy with default parameters:

```bash
./deploy.sh
```

Alternatively, specify the region and VM size:

```bash
./deploy.sh swedencentral Standard_D2als_v6
```

Azure CLI prompts for the administrator password.

## Verification

### HTTP connectivity and load balancing

Replace PUBLIC_IP with the deployment output.

```bash
curl -i http://PUBLIC_IP
```

Send multiple requests to verify traffic distribution:

```bash
for i in {1..20}; do
  curl -sS --max-time 5 http://PUBLIC_IP
done | sort | uniq -c
```

Azure Load Balancer uses five-tuple hash-based distribution,
not round-robin scheduling.

### Availability zones

```bash
az vmss list-instances \
  -g rg-lab04-compute \
  -n vmss-lab04 \
  --query "[].{ID:instanceId,Zone:zones[0],State:provisioningState}" \
  -o table
```

### Autoscaling

- Scale-out: average CPU above 70% over 5 minutes.
- Scale-in: average CPU below 25% over 10 minutes.
- Minimum capacity: 2 instances.
- Maximum capacity: 4 instances.

Generate CPU load on both initial instances using Azure
Run Command, without exposing SSH:

```bash
for id in 0 1; do
  MSYS_NO_PATHCONV=1 az vmss run-command invoke \
    -g rg-lab04-compute \
    -n vmss-lab04 \
    --instance-id "$id" \
    --command-id RunShellScript \
    --scripts 'timeout 600s yes >/dev/null & timeout 600s yes >/dev/null & wait' &
done
wait
```

This test assumes two vCPUs per VM and instance IDs 0 and 1.
Check the actual instance IDs before running it.

Monitor Percentage CPU and Autoscale run history in Azure Monitor.

## Design Decisions

- Uniform orchestration for consistent VM configuration.
- Standard Load Balancer for Layer 4 traffic distribution.
- Explicit outbound rules instead of a separate NAT Gateway
  to avoid additional infrastructure.
- Cloud-init for automated configuration of new instances.
- Asymmetric autoscaling thresholds and cooldown periods
  to reduce scaling oscillations.
- Parameterized region and VM size to accommodate regional
  availability and subscription quota restrictions.

## Troubleshooting

Check SKU availability:

```bash
az vm list-skus \
  --location swedencentral \
  --resource-type virtualMachines \
  --zone \
  -o table
```

Check subscription quotas:

```bash
az vm list-usage --location swedencentral -o table
```

SKU availability and sufficient vCPU quota are separate
requirements for successful deployment.

## Verified Results

Tested on 2026-12-07:

- Region: Sweden Central.
- VM size: Standard_D2als_v6.
- Bicep compilation, validation and what-if: successful.
- Infrastructure deployment: successful.
- HTTP connectivity: successful.
- Initial instances distributed across zones 1 and 2.
- Load balancing across both initial instances: verified.
- Automatic scale-out from 2 to 4 instances: verified.
- Maximum configured capacity reached successfully.
- Automatic scale-in from 4 to 3 instances: verified.
- Automatic nginx configuration on the new instance: verified.
- HTTP traffic distribution across all three instances: verified.

## Limitations

This is a learning environment, not a production deployment.
HTTPS, hardened authentication and advanced monitoring
are outside the current scope.

## Cleanup

Delete the dedicated lab resource group after testing:

```bash
az group delete -n rg-lab04-compute --yes
```

Verify that the resource group no longer exists:

```bash
az group exists -n rg-lab04-compute
```
