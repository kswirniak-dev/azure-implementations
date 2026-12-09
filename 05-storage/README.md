# 05 – Azure Storage and Data Protection

## Goal

Deploy and manage Azure Storage using Bicep, with secure
data access, lifecycle management, data recovery and SMB
file sharing.

## Architecture

- General-purpose v2 Storage Account (Standard LRS).
- Minimum TLS version: 1.2.
- Anonymous blob access disabled.
- Private blob container: documents.
- Blob and container soft delete: 7 days.
- Lifecycle management policy.
- Azure Files SMB share: shared-docs (5 GiB quota).
- Optional Recovery Services Vault and backup policy.

## Deployment

Deploy Storage resources without Azure Backup:

```bash
./deploy.sh
```

Specify a different region if required:

```bash
./deploy.sh polandcentral
```

Azure Backup deployment is controlled by the deployBackup
Bicep parameter and is disabled by default.

## Data Access and Security

### Microsoft Entra ID and RBAC

Assign the Storage Blob Data Contributor role at the
container scope, following the principle of least privilege.

Upload a test document:

```bash
az storage blob upload \
  --account-name "$ST" \
  --container-name documents \
  --name test.txt \
  --file test.txt \
  --auth-mode login
```

Management plane permissions do not automatically grant
data plane permissions.

### Service SAS and Stored Access Policy

A read-only Service SAS was generated for a single blob,
using a stored access policy with a 24-hour validity period.

Test results:

| Operation                    | HTTP status                  |
| ---------------------------- | ---------------------------- |
| Anonymous access             | 409 PublicAccessNotPermitted |
| Access using SAS             | 200 OK                       |
| Access after policy deletion | 403 AuthenticationFailed     |

Deleting the stored access policy revoked access without
regenerating the storage account key or deleting the blob.

## Data Protection

Blob soft delete was tested by deleting and restoring
a test document using Azure CLI.

```bash
az storage blob undelete \
  --account-name "$ST" \
  --container-name documents \
  --name test.txt \
  --auth-mode login
```

The restored document was downloaded and compared with
the original using SHA-256 checksums.

```bash
sha256sum test.txt restored.txt
```

Both checksums were identical, confirming data integrity.

## Lifecycle Management

| Action       | Days after last modification |
| ------------ | ---------------------------: |
| Move to Cool |                           30 |
| Move to Cold |                           90 |
| Delete       |                          365 |

The policy applies to block blobs in the documents
container.

The deployed policy configuration was verified using
Azure CLI. Manual tier changes and downloading from
the Cold tier were successfully tested.

Automatic lifecycle policy execution was not tested.

## Azure Files

The SMB share was successfully mounted on Windows
using PowerShell and storage account key authentication.

Verified:

- TCP connectivity on port 445.
- SMB authentication and drive mapping.
- File creation and listing.
- Reading file contents from the mounted share.

Identity-based SMB authentication was not configured.

## Troubleshooting

### Regional feature availability

The initial deployment in Poland Central failed with:

    FeatureNotSupportedForAccount
    tierToArchive is not supported for the account.

Replacing tierToArchive with tierToCold resolved
the deployment issue.

Successful Bicep compilation and what-if predictions
do not guarantee successful deployment.

### RBAC propagation

The initial blob upload failed due to insufficient
data plane permissions.

After assigning Storage Blob Data Contributor at the
container scope and allowing time for propagation,
the upload succeeded.

## Design Decisions

- LRS to minimize laboratory costs.
- Container-scoped RBAC to limit permissions.
- Stored access policy to demonstrate SAS revocation.
- Soft delete to protect against accidental data deletion.
- Lifecycle management to optimize storage costs.
- Conditional deployment to separate Storage and Backup tests.

## Verified Results

Tested on 2026-12-08 and 2026-12-09:

- Bicep compilation and what-if: successful.
- Deployment script: successful.
- Conditional deployment: successful.
- Entra ID and container-scoped RBAC: verified.
- Anonymous access prevention: verified.
- Service SAS authorization and revocation: verified.
- Blob soft delete and recovery: verified.
- SHA-256 integrity verification: successful.
- Cold tier access: verified.
- Lifecycle policy configuration: verified.
- Azure Files SMB read/write operations: verified.
- Resource group cleanup: successful.

## Limitations and Next Steps

- Azure Backup and VM restore tests are pending.
- Automatic lifecycle policy execution was not tested.
- Container soft delete was configured but not tested.
- Private endpoints and identity-based SMB authentication
  are outside the current laboratory scope.

## Cleanup

Disconnect the SMB drive before deleting the resource group.

```bash
az group delete -n rg-lab05-storage --yes
az group exists -n rg-lab05-storage
```

For detailed test procedures and results, see [TESTING.md](TESTING.md).
