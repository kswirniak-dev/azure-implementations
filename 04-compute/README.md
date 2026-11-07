# 04 – Compute with High Availability

## Goal

A scalable, zone-resilient HTTP frontend: a VM Scale Set distributed across 3 availability zones behind a Standard Load Balancer, with CPU-based autoscaling and configuration via cloud-init.

## What It Deploys

- VNet + NSG (HTTP access from the internet)
- Standard LB (zone-redundant public IP, HTTP health probe, 80→80 rule)
- VMSS with 2× B1s instances, Ubuntu 24.04, zones 1–3, cloud-init installing nginx with a webpage displaying the hostname
- Autoscale: 2–4 instances, scale-out when CPU > 70% (5 min), scale-in when CPU < 25% (10 min)

## Deployment

```bash
./deploy.sh
```

## Verification

1. Open `http://<publicIp>` several times — the hostname in the response changes between instances (LB round-robin).
2. Autoscaling test: `stress-ng --cpu 2` on an instance via SSH → after ~5 min, capacity increases to 3 (`az vmss list-instances`).
3. `az vmss show -n vmss-lab04 -g rg-lab04-compute --query zones` → availability zone distribution.

## Design Decisions

- **Uniform orchestration** — simpler for the lab; Flexible is a natural extension (mixing SKUs).
- **Standard LB instead of Application Gateway** — Layer 4 is sufficient for the HTTP demo; App Gateway costs ~10× more. WAF/L7 is described as an alternative.
- **Cloud-init in `customData` instead of a VM extension** — configuration is applied at instance startup and also works during scale-out.
- **Asymmetric autoscaling thresholds (70/25) and cooldown periods** — protection against flapping.

## Cleanup

```bash
az group delete -n rg-lab04-compute --yes --no-wait
```
