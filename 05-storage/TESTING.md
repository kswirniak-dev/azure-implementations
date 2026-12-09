# Lab 05 — Storage verification runbook

Manual integration tests for the disposable Storage environment. Run from `05-storage` in Git Bash (Windows), except the SMB section, which uses PowerShell. These procedures are based on the successful sessions of 2026-12-08 and 2026-12-09; this assembled runbook has not been rerun end-to-end. Azure Backup is intentionally excluded.

## Preconditions and safety

- Azure CLI, Bicep, Bash (Git Bash on Windows), curl, sha256sum and PowerShell.
- Authenticated Azure CLI session in the intended subscription. Confirm it locally with `az account show --query name -o tsv`.
- Permission to deploy resources, assign RBAC at container scope and retrieve the lab account key. Shared Key must be permitted for the Service SAS and SMB tests.
- Use only a disposable `rg-lab05-storage` group and synthetic data. Do not use an existing production account or share. Check the target before deletion.
- Do not enable shell tracing (`set -x`), print tokens/keys, commit credentials, or publish raw terminal logs. Commands may generate billable storage operations and early-deletion fees. Stop after any unexpected result and investigate.

## T01 — Deployment and conditional resources

```bash
RG=rg-lab05-storage
bash -n deploy.sh
az bicep build --file main.bicep
az group create -n "$RG" -l polandcentral \
  --tags environment=dev project=az104-portfolio
az deployment group validate -g "$RG" --template-file main.bicep \
  --parameters deployBackup=false --query properties.provisioningState -o tsv
az deployment group what-if -g "$RG" --template-file main.bicep \
  --parameters deployBackup=false
```

On an empty group, expect six resources to be created and no vault or backup policy. Review changes before proceeding.

```bash
./deploy.sh
az deployment group show -g "$RG" -n main \
  --query properties.provisioningState -o tsv
ST=$(az deployment group show -g "$RG" -n main \
  --query properties.outputs.storageAccountName.value -o tsv)
az deployment group show -g "$RG" -n main \
  --query properties.outputs.vaultName.value -o tsv
az storage account show -g "$RG" -n "$ST" \
  --query '{Kind:kind,SKU:sku.name,Tier:accessTier,Anonymous:allowBlobPublicAccess}' -o table
```

Expected: `Succeeded`, GPv2 / Standard_LRS / Hot / anonymous access false, empty `vaultName`. For a failed deployment, inspect the failed operations (Git Bash):

```bash
az deployment operation group list -g "$RG" -n main \
  --query "[?properties.provisioningState=='Failed'].{Resource:properties.targetResource.resourceName,Error:properties.statusMessage}" -o jsonc
```

**Observed:** what-if predicted six creates. First deployment failed with `FeatureNotSupportedForAccount` / `tierToArchive is not supported for the account` in Poland Central. Storage Account remained provisioned. Replacing `tierToArchive` with `tierToCold` resolved the failure; deployment succeeded with empty vault output. This proves neither universal regional unavailability nor support in every other region.

## T02 — Entra ID and least-privilege RBAC

Use the existing synthetic `test.txt` only if appropriate; otherwise create it in a temporary directory outside the repository. The command below uses a new directory and does not change repository files.

```bash
WORK=$(mktemp -d)
printf '%s\n' 'Azure Storage Lab 05 - test document' > "$WORK/test.txt"
az storage blob upload --account-name "$ST" --container-name documents \
  --name test.txt --file "$WORK/test.txt" --auth-mode login
```

On a fresh account without effective blob data permissions, expect authorization failure. If existing inherited permissions allow upload, record that instead; do not remove unrelated assignments merely to force a negative test.

```bash
USER_ID=$(az ad signed-in-user show --query id -o tsv)
ST_ID=$(az storage account show -g "$RG" -n "$ST" --query id -o tsv)
SCOPE="$ST_ID/blobServices/default/containers/documents"
MSYS_NO_PATHCONV=1 az role assignment create \
  --assignee-object-id "$USER_ID" --assignee-principal-type User \
  --role 'Storage Blob Data Contributor' --scope "$SCOPE"
MSYS_NO_PATHCONV=1 az role assignment list --assignee "$USER_ID" \
  --scope "$SCOPE" --include-inherited \
  --query '[].{Role:roleDefinitionName,Scope:scope}' -o table
az storage blob upload --account-name "$ST" --container-name documents \
  --name test.txt --file "$WORK/test.txt" --auth-mode login
```

Allow RBAC propagation if the second upload initially fails. If the first upload already succeeded, skip the duplicate upload; confirm the intended role/scope before changing assignments. Expected: successful upload without an account key. **Observed:** initial upload denied; upload succeeded after role assignment and a short delay.

## T03 — Anonymous access blocked

```bash
BLOB_URL="https://${ST}.blob.core.windows.net/documents/test.txt"
curl -i "$BLOB_URL"
```

Expected: access denied, not 200. Exact status depends on API version. **Observed:** HTTP 409, `PublicAccessNotPermitted`.

## T04 — Read-only Service SAS and revocation

Use an unused policy identifier; do not reuse an old revoked identifier. CLI may warn that it will retrieve the account key using management-plane permissions. This is expected in this lab; do not display the key. Run in Git Bash.

```bash
POLICY="read-$(date -u +%Y%m%d%H%M%S)"
EXPIRY=$(date -u -d '+24 hours' +%Y-%m-%dT%H:%M:%SZ)
az storage container policy create --account-name "$ST" \
  --container-name documents --name "$POLICY" --permissions r \
  --expiry "$EXPIRY" --auth-mode key
az storage container policy list --account-name "$ST" \
  --container-name documents --auth-mode key -o jsonc
SAS=$(az storage blob generate-sas --account-name "$ST" \
  --container-name documents --name test.txt --policy-name "$POLICY" \
  --https-only --auth-mode key -o tsv)
```

Confirm generation succeeded and the variable is nonempty without printing it. Allow policy propagation (up to 30 seconds).

```bash
curl -i "${BLOB_URL}?${SAS}"
az storage container policy delete --account-name "$ST" \
  --container-name documents --name "$POLICY" --auth-mode key
curl -i "${BLOB_URL}?${SAS}"
```

Use the same token for both requests. If necessary, retry after propagation; do not generate another token. Expected: first request 200 and synthetic content, second request 403. No account key rotation. Do not use verbose curl or share expanded URLs.

```bash
unset SAS
```

**Observed:** original policy `read-24h`, permission `r`, 24-hour validity; HTTP 200 returned the document, then HTTP 403 `AuthenticationFailed` with detail `SAS identifier cannot be found for specified signed identifier`. Read-only scope was configured; a write-denial request was not separately tested. The unique policy ID in this runbook is a repeatability improvement over the original name.

## T05 — Blob soft delete and data integrity

Verify target is only the synthetic blob, then delete it. Blob soft delete retention is configured for seven days.

```bash
az storage blob delete --account-name "$ST" --container-name documents \
  --name test.txt --auth-mode login
az storage blob list --account-name "$ST" --container-name documents \
  --auth-mode login -o table
az storage blob list --account-name "$ST" --container-name documents \
  --include d --auth-mode login \
  --query '[].{Name:name,Deleted:deleted,RemainingDays:properties.remainingRetentionDays}' -o table
az storage blob undelete --account-name "$ST" --container-name documents \
  --name test.txt --auth-mode login
az storage blob list --account-name "$ST" --container-name documents \
  --auth-mode login -o table
az storage blob download --account-name "$ST" --container-name documents \
  --name test.txt --file "$WORK/restored.txt" --auth-mode login
sha256sum "$WORK/test.txt" "$WORK/restored.txt"
```

Expected: deleted blob absent from ordinary listing, present with `--include d`, visible again after undelete; identical SHA-256 hashes. **Observed:** `test.txt True 6` in deleted listing; original and restored files had identical SHA-256 (`66d0034c6ef044ec740ca0a1b960d11dab8ddb39bc307d7b140f68e58b6a1a35`). Hash may differ in other runs due to file encoding or line endings; compare within each run.

## T06 — Manual access tier transitions and policy inspection

```bash
az storage blob show --account-name "$ST" --container-name documents \
  --name test.txt --auth-mode login --query properties.blobTier -o tsv
az storage blob set-tier --account-name "$ST" --container-name documents \
  --name test.txt --tier Cool --auth-mode login
az storage blob show --account-name "$ST" --container-name documents \
  --name test.txt --auth-mode login --query properties.blobTier -o tsv
az storage blob set-tier --account-name "$ST" --container-name documents \
  --name test.txt --tier Cold --auth-mode login
az storage blob show --account-name "$ST" --container-name documents \
  --name test.txt --auth-mode login --query properties.blobTier -o tsv
az storage blob download --account-name "$ST" --container-name documents \
  --name test.txt --file "$WORK/cold.txt" --auth-mode login
sha256sum "$WORK/test.txt" "$WORK/cold.txt"
az storage account management-policy show -g "$RG" --account-name "$ST" \
  --query policy.rules -o jsonc
```

Expected: Cold is readable without rehydration, equal hashes; policy enabled, filter `blockBlob` and prefix `documents/`, actions `tierToCool` 30, `tierToCold` 90, `delete` 365 using `daysAfterModificationGreaterThan`. **Observed:** Cold confirmed by `blob show`, identical downloaded hash, deployed policy confirmed. The `blobTierInferred` field was absent in the final CLI table; no claim about its final value. Automatic policy execution and Archive were not tested. Moving or deleting Cold/Cool data early may incur charges.

## T07 — Azure Files SMB on Windows (PowerShell)

Open a separate PowerShell terminal. Verify Z: is unused (choose another free letter if needed). Do not use persistent credentials or a production share.

```powershell
$st = az deployment group show -g rg-lab05-storage -n main `
  --query properties.outputs.storageAccountName.value -o tsv
Test-NetConnection -ComputerName "$st.file.core.windows.net" -Port 445
```

Proceed only if TCP connectivity succeeds. The key must not be printed, stored in the repository or passed to a transcript.

```powershell
$key = az storage account keys list -g rg-lab05-storage `
  --account-name $st --query "[0].value" -o tsv
$secureKey = ConvertTo-SecureString $key -AsPlainText -Force
$cred = [PSCredential]::new("localhost\$st", $secureKey)
New-PSDrive -Name Z -PSProvider FileSystem `
  -Root "\\$st.file.core.windows.net\shared-docs" -Credential $cred
Set-Content -Path Z:\test.txt -Value "Azure Files - SMB test"
Get-ChildItem Z:\
Get-Content Z:\test.txt
```

Expected: `TcpTestSucceeded: True`, file listed and content returned. **Observed:** TCP 445 open, nonpersistent mapping succeeded, file `test.txt` 24 bytes, content `Azure Files - SMB test`. Identity-based SMB auth not configured. Optional independent check through Azure CLI (not separately confirmed in recorded run):

```bash
az storage file list --account-name "$ST" --share-name shared-docs \
  --auth-mode key -o table
```

In PowerShell, disconnect and clear variables:

```powershell
Remove-PSDrive -Name Z
Remove-Variable key, secureKey, cred
```

## T08 — Cleanup

Check locally that the group contains only the disposable lab infrastructure. Removing the group is destructive. Do not apply this procedure to a vault containing backup data; the backup runbook will need different cleanup steps.

```bash
az resource list -g "$RG" -o table
az group delete -n "$RG" --yes
az group exists -n "$RG"
```

Expected: `false`. **Observed:** `false` on 2026-12-09. No claim is made about cost totals or deletion of local test files. Keep only the test documentation in Git; local synthetic files may be removed individually if no longer needed.

## Results summary (2026-12-08 / 2026-12-09)

| Test | Result |
|---|---|
| T01 Deployment and conditional resources | Pass after Cold substitution |
| T02 Entra ID, container-scoped RBAC | Pass after role propagation |
| T03 Anonymous access | Pass (409) |
| T04 Service SAS and revocation | Pass (200 → 403) |
| T05 Soft delete and checksum verification | Pass |
| T06 Cold access and policy configuration | Pass; policy execution not tested |
| T07 SMB read/write | Pass |
| T08 Resource group cleanup | Pass |

Not tested: automatic lifecycle policy execution, container restore, Archive, explicit SAS write denial, identity-based SMB, Backup and VM restore. Evidence consists of observed CLI/PowerShell output summarized here; raw logs and secrets are deliberately excluded.

For subsequent runs, record date, region, relevant configuration, commit SHA, test ID, expected/observed result, pass/fail and sanitized evidence. Keep historical results separate from new observations.
