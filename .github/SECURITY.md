# Security policy

## Supported versions

TraineeLab has no releases. Only the current state of the `main` branch is supported; the *Deploy to Azure* button always deploys it. Fixes are made on `main`; to get them, deploy the lab again.

## Reporting a vulnerability

Please **do not open a public issue** for security problems. Report them privately through GitHub instead: [Report a vulnerability](https://github.com/sredlin/TraineeLab/security/advisories/new) (tab *Security* → *Advisories*). Reports in English or German are welcome.

Please include:

- the affected file, module or parameter,
- the deployment settings involved (without passwords or other secrets),
- the steps to reproduce and the impact you expect.

TraineeLab is maintained by one volunteer. Reports are handled on a best-effort basis; there is no guaranteed response time.

## Scope

TraineeLab is a training environment that runs in your own Azure subscription. Its security boundary is network access:

- Only the Exchange server and the Windows 11 client have public IP addresses. Domain controllers and the file server have none.
- Remote Desktop is only allowed from the source the operator sets when deploying. The documentation asks for a single address, such as the operator's own public IP address. The template rejects `*`, `Any`, `Internet` and every prefix ending in `/0`; any other broad range is the operator's responsibility.
- Exchange (HTTP/HTTPS and SMTP) is published **without a web application firewall** and is protected only by restricting the source address. By default it uses the same source as Remote Desktop; the operator can open it to the internet through deployment parameters.

**In scope**, for example:

- The template or the scripts expose a port or service beyond the documented source restrictions, or ignore the parameters that set them.
- Passwords, keys or other secrets end up in logs, run command output, deployment outputs, the lab info files on the servers or in this repository.
- Software is downloaded without a pinned version or hash check where the repository claims one.
- Managed identities or role assignments get more permissions than documented.

**Out of scope:**

- The deliberate legacy issues in the lab data, such as permissions for individual users or a scan share with full control for everyone. They are training material.
- Documented trade-offs: Exchange web access and SMTP without a web application firewall (opening them to the internet is the operator's decision), the shared administrator connection in Remote Desktop Manager on the client, lab passwords that do not expire, Exchange running as a trial.
- Vulnerabilities in Microsoft products: report them to the [Microsoft Security Response Center](https://msrc.microsoft.com/report). Vulnerabilities in other vendors' software: report them to that vendor.
- The configuration of your Azure subscription or tenant outside the lab.

## Running the lab safely

- Keep the allowed source as narrow as possible, ideally your own public IP address.
- Open Exchange to the internet only for as long as an exercise needs it; see [Deployment](https://github.com/sredlin/TraineeLab/blob/main/docs/deployment.md#after-the-deployment).
- After the first automatic update run, installing updates is the administrators' job, as in a real company.
- When you remove a lab, always remove its DNS delegation as well, otherwise the subdomain can be taken over; see [Operations](https://github.com/sredlin/TraineeLab/blob/main/docs/operations.md#remove-the-lab).
