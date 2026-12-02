# Trainer guide

How to prepare labs for a group of trainees, check them and remove them at the end of the training. This guide is for the trainer who manages the Azure subscription. What trainees do themselves is in [Deployment](deployment.md), day-to-day operation in [Operations](operations.md).

Placeholders: `<k>` = a trainee's initials (3 letters, lower case), `<zone>` = the parent DNS zone, for example `lab.example.com`, `<zone-rg>` = its resource group, `<region>` = the Azure region of the labs, `<upn>` = a trainee's sign-in name in the tenant of the subscription. The Azure CLI commands run in [Azure Cloud Shell](https://shell.azure.com) (Bash) or locally.

## Checklist

| When | Task | Section |
| --- | --- | --- |
| once | Parent DNS zone with delegation and lock | [Parent DNS zone](#parent-dns-zone) |
| per training group | Subscription, region, quota, budget | [Subscription, region and quota](#subscription-region-and-quota), [Costs](#costs) |
| per trainee | Initials, resource group, roles, demo tenant | [Prepare each trainee](#prepare-each-trainee) |
| before the start | Hand over the values | [Hand over](#hand-over) |
| after the deployments | Check the labs and delegations | [Check the labs](#check-the-labs) |
| at the end | Remove labs, delegations and roles | [Remove the labs](#remove-the-labs) |

## Parent DNS zone

Every lab gets the public subdomain `<k>.<zone>` for mail and its Let's Encrypt certificate. All subdomains are delegated from one parent zone that you set up once:

1. Create the zone in its own resource group, in the same subscription as the labs; the template only looks for it there. Keep nothing else in this resource group, because trainees get *DNS Zone Contributor* on it (see [Prepare each trainee](#prepare-each-trainee)).

   ```bash
   az group create -n <zone-rg> -l <region>
   az network dns zone create -g <zone-rg> -n <zone>
   az network dns zone show -g <zone-rg> -n <zone> --query nameServers -o tsv
   ```

2. Delegate `<zone>`: enter the four name servers as NS records at your registrar or in the zone above it (for `lab.example.com` in `example.com`).
3. Check that `nslookup -type=NS <zone>` returns the Azure name servers.
4. Protect the zone against deletion with a *CanNotDelete* lock on its SOA record set ([Microsoft](https://learn.microsoft.com/azure/dns/dns-protect-zones-recordsets#protecting-against-zone-deletion)). Trainees with *DNS Zone Contributor* cannot remove the lock, and their deployments can still add NS records. Run this in Cloud Shell (PowerShell):

   ```powershell
   New-AzResourceLock -LockLevel CanNotDelete -LockName protect-parent-zone -ResourceName '<zone>/@' `
       -ResourceType Microsoft.Network/DNSZones/SOA -ResourceGroupName '<zone-rg>'
   ```

If the zone is missing, the first deployment creates it, but without the delegation the Let's Encrypt certificate fails. So create it beforehand.

**Let's Encrypt limits:** Let's Encrypt issues at most 50 certificates per registered domain and at most 5 for the same set of names, each within 7 days ([rate limits](https://letsencrypt.org/docs/rate-limits/)). For `lab.example.com` the registered domain is `example.com`, so all trainees share the 50 certificates, together with any other Let's Encrypt certificates of that domain. Every new lab requests a certificate, including a rebuild after deleting the lab. For large groups, spread the first deployments over several days, and use `letsEncryptStaging = true` for test deployments. After five certificates for the same lab within 7 days, Let's Encrypt issues no further one; until the window has passed, the trainee deploys with `letsEncryptStaging = true`.

## Subscription, region and quota

- **One subscription for the group, one resource group per trainee.** Trainees need no permissions on the subscription. A lab runs in the region of its resource group.
- **Region:** choose a region that offers all VM sizes of the lab (see [Architecture](architecture.md#resources)). The lab uses no availability zones. A size that shows `NotAvailableForSubscription` for the whole region cannot be deployed:

  ```bash
  for size in Standard_B2ms Standard_E4s_v5 Standard_D4s_v5 Standard_B2s_v2; do
    az vm list-skus -l <region> --size $size --all -o table
  done
  ```

- **Quota:** vCPU quotas apply per subscription and region, and deallocated VMs count as well ([Microsoft](https://learn.microsoft.com/azure/virtual-machines/quotas)). The auto-shutdown saves money, not quota. Multiply the values per lab by the number of trainees:

  | Quota | per lab | with second DC |
  | --- | --- | --- |
  | BS family (DC, client) | 4 | 6 |
  | ESv5 family (Exchange) | 4 | 4 |
  | DSv5 family (file server while it generates the sample data) | 4 | 4 |
  | BSv2 family (file server afterwards) | 2 | 2 |
  | Total regional vCPUs | 12 | 14 |

  The DSv5 quota is free again once a file server has shrunk itself, so staggered deployments need less of it. Without the client, subtract 2 from the BS family and the total. Check the current usage with `az vm list-usage -l <region> -o table` and request more in good time: [Increase VM-family vCPU quotas](https://learn.microsoft.com/azure/quotas/per-vm-quota-requests).

## Prepare each trainee

1. **Initials:** three letters, unique in the group and not yet used as a subdomain in `<zone>`. The deployment writes the NS record `<k>`: two labs with the same initials overwrite each other's delegation. Initials already in use:

   ```bash
   az network dns record-set ns list -g <zone-rg> -z <zone> --query "[?name!='@'].name" -o tsv
   ```

2. **Resource group and roles:**

   ```bash
   k=abc
   upn='<upn>'
   az group create -n rg-exlab-$k -l <region>
   az role assignment create --assignee "$upn" --role Owner --scope "$(az group show -n rg-exlab-$k --query id -o tsv)"
   az role assignment create --assignee "$upn" --role "DNS Zone Contributor" --scope "$(az group show -n <zone-rg> --query id -o tsv)"
   ```

   Owner is needed because the template assigns roles to two managed identities: the Exchange server gets *DNS Zone Contributor* on its own zone for the certificate, the file server *Virtual Machine Contributor* on the resource group for its resize. No Entra role in the tenant is needed.

3. **Microsoft 365 demo tenant:** one per trainee, with Microsoft 365 E5 (a CDX tenant or a Microsoft 365 E5 trial). The licence also covers Windows 11 and Microsoft 365 Apps on the client, see [Deployment](deployment.md#prerequisites). Labs should not share a tenant: Microsoft does not support more than one Entra Connect Sync server per tenant ([topologies](https://learn.microsoft.com/entra/identity/hybrid/connect/plan-connect-topologies)). Never connect a lab to the company tenant. Demo tenants and trials expire, so check that they last for the whole training.

**Reach of the roles:**

- **Owner** also lets the trainee grant other people access to their resource group. If you do not want that, assign *Contributor* plus *Role Based Access Control Administrator* with a condition that only allows the roles *DNS Zone Contributor* and *Virtual Machine Contributor* ([delegate with conditions](https://learn.microsoft.com/azure/role-based-access-control/delegate-role-assignments-portal)). This variant is not covered by the acceptance tests of the lab.
- **DNS Zone Contributor** on `<zone-rg>` covers every zone and record set in that resource group: a trainee can change or delete the delegations of other trainees. A narrower scope does not work, because the template deploys the delegation into `<zone-rg>`. The lock from [Parent DNS zone](#parent-dns-zone) protects the zone itself; the activity log of `<zone-rg>` shows who changed what, and [Check the labs](#check-the-labs) finds orphaned delegations.

## Hand over

Each trainee receives:

- the initials `<k>` and the resource group `rg-exlab-<k>`,
- `<zone>` and `<zone-rg>` for the parameters `parentDnsZoneName` and `parentDnsZoneResourceGroup`,
- the account of their demo tenant,
- the agreed shutdown time, if it differs from the default 19:00.

Trainees set their own passwords and their own public IP address and follow [Deployment](deployment.md). A deployment takes several hours including the background work, so it is best started in the morning.

## Costs

- The main items are listed in [Operations](operations.md#keep-an-eye-on-costs). Estimate the costs with the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/) and the sizes from [Architecture](architecture.md#resources): VMs only cost money while they run (the first DC always runs, the other VMs until the shutdown time), disks and public IP addresses also while the VMs are deallocated.
- Create a budget for the subscription with alerts, for example at 80 % of the planned amount ([Create a budget](https://learn.microsoft.com/azure/cost-management-billing/costs/tutorial-acm-create-budgets)). A budget only sends alerts; it does not stop any VM.
- Agree a shutdown time (`autoShutdownTime`) that matches the training hours.
- Remove labs that are no longer needed.

## Check the labs

Resource groups of the group:

```bash
az group list --query "[?starts_with(name, 'rg-exlab-')].name" -o tsv
```

Check all labs with `tools/Test-LabDeployment.ps1` from a clone of this repository (PowerShell 7 with Azure CLI, Run Command permission on the resource groups):

```powershell
foreach ($k in 'abc', 'def', 'ghi') {
    ./tools/Test-LabDeployment.ps1 -ResourceGroup "rg-exlab-$k"
    "rg-exlab-$k`: exit code $LASTEXITCODE"
}
```

Exit code 0 means the lab is complete; what the tool checks and what 1 and 2 mean is in [Operations](operations.md#check-the-lab). Stopped VMs are reported as `PENDING`.

Orphaned delegations, that is NS records without a lab, can be taken over by someone else (subdomain takeover). Find them:

```bash
for k in $(az network dns record-set ns list -g <zone-rg> -z <zone> --query "[?name!='@'].name" -o tsv); do
  [ "$(az group exists -n rg-exlab-$k)" = true ] || echo "orphaned delegation: $k"
done
```

Roles of a trainee: `az role assignment list --assignee <upn> --all -o table`.

## Remove the labs

For each trainee, remove the delegation, the resource group and the role on `<zone-rg>`. The role on `<zone-rg>` stays when the lab's resource group is deleted.

```bash
for k in abc def ghi; do
  az network dns record-set ns delete -g <zone-rg> -z <zone> -n $k --yes
  az group delete -n rg-exlab-$k --yes --no-wait
done
az role assignment delete --assignee '<upn>' --role "DNS Zone Contributor" --scope "$(az group show -n <zone-rg> --query id -o tsv)"
```

Run the last command once per trainee. Afterwards, check with the loop from [Check the labs](#check-the-labs) that no delegation is left. The parent zone stays for the next group. The demo tenants are not part of the lab and are not removed by these steps.
