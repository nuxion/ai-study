# How to Sandbox AI Agents in 2026

Source: https://northflank.com/blog/how-to-sandbox-ai-agents

## Isolation Technologies Compared

### Standard Docker Containers
- Linux namespaces + cgroups, shared host kernel
- Fast startup (ms), minimal overhead
- Kernel vulnerability = container escape
- Only for trusted, vetted code

### gVisor (User-space Kernel)
- Intercepts syscalls in user space (Sentry process)
- Reduces host kernel attack surface to minimal vetted subset
- 10-30% overhead on I/O-heavy workloads
- Good for compute-heavy AI workloads

### Firecracker microVMs
- Lightweight VMs with minimal device emulation, own Linux kernel in KVM
- Boots in ~125ms, <5 MiB overhead per VM, up to 150 VMs/sec/host
- Hardware-level isolation — must escape guest kernel AND hypervisor
- Best for untrusted code, multi-tenant

### Kata Containers
- Orchestrates multiple VMMs (Firecracker, Cloud Hypervisor, QEMU)
- microVM isolation through standard container APIs
- Kubernetes-native, boots in ~200ms
- Best for production K8s needing VM-level security

## Best Practices
- Default to microVMs for untrusted code
- Defense-in-depth: sandboxing + monitoring + approval gates + signed artifacts
- Start narrow, expand gradually
- Test malicious failure modes
- Monitor all agent actions
