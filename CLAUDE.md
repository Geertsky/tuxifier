# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

The Ansible collection `geertsky.tuxifier`: one role, `ansible_tuxifier`, and two modules. It partitions the disks of a bare-metal
server and installs Rocky, AlmaLinux, RHEL or Fedora from an initramfs. The sibling repositories `dracut-incubator` (the initramfs),
`python-nest` (the Python and tools inside it) and `tuxifier-playbook` (example playbook and inventory) are in the parent directory.

The [README](README.md), the [role README](roles/ansible_tuxifier/README.md) (variables and behavior) and
[tests/README.md](tests/README.md) (test environment) are the detailed documentation.

## Commands

```bash
tox                                    # linters, unit tests of the module and ansible-test
tox -e yamllint -- roles/              # one tool on one path
tox -e ansible-lint
tox -e py314                           # unit tests
tox -e py314 -- tests/unit/plugins/modules/test_generate_minimal_install_info.py -k <name>   # a single test
tox -e ansible-test-sanity             # runs on a copy staged as ansible_collections/geertsky/tuxifier
ansible-galaxy role install -r requirements.yml    # the storage role, which is not a collection dependency
```

Installation tests run in throwaway qemu VMs. They need KVM, passwordless sudo and a sysimage, and take minutes per environment:

```bash
tox -e qemu-rocky9-bios-poweroff-lvm   # qemu-<distro>-<bios|uefi>-<poweroff|continue>-<layout>
tox -e qemu-rocky9-uefi-selinux        # qemu-<distro>-<firmware>-<scenario>
tests/scripts/run-tier.sh -n smoke     # list a tier (smoke, layouts, full); without -n it runs
tests/scripts/run-parallel.sh -m <mirror url> ENV...
```

The end-to-end test on the six libvirt VMs is the skill `/tuxifier:test-installers`.

## Architecture

### Where the code runs

- The role runs over ssh **in the initramfs**, not in an installed OS. The playbook sets `PATH` and `CONDA_PREFIX` to the python-nest
  environment (`/local/conda/envs/python-nest`), where `wipefs`, `lvm`, `rpm`, `blivet` and the other tools come from.
- The install target is mounted at `/tuxifier-sysroot` inside a private mount namespace (`/root/namespaces/tuxifier-sysroot`). Tasks enter
  it by setting `ansible_shell_executable` to one of the shells in `roles/ansible_tuxifier/files/`: `namespaced-ansible-shell` (namespace) or
  `namespaced-chrooted-ansible-shell` (namespace and chroot). A task without it does not see the mounts.
- Tasks in the chroot are delegated to an extra inventory host `<host>_chroot`, created with `add_host` in `minimal_install.yml`, so that
  their facts do not replace those of the installer. This host sees group and play variables, but not the host_vars or facts of the original host.
- `generate_minimal_install_info` is delegated to `localhost` with `/usr/bin/python3`: it resolves the package URLs with the `dnf` API, so
  the controller needs `python3-dnf`.

### Flow of the role

`tasks/main.yml` is the entry point: safety checks and optional disk wipe, storage layout, then inside the namespace the chroot preparation,
storage configuration, minimal install, post install (passwords, keys, boot loader) and optional SELinux relabel (`serestorecon` module),
and finally `continue_install.yml`, which lets the initramfs boot on into the installed system or power off.

- **Storage** is delegated to the `linux-system-roles.storage` role (pinned in `requirements.yml`). `ansible_tuxifier__installdisk` is its
  `storage_pools`, with every `mount_point` prefixed with `/tuxifier-sysroot`. The fstab of the installed system is the fstab of the
  initramfs with the prefix removed. md arrays and volume groups that exist are assembled and activated first, else a rerun recreates them.
- **Package install** has two stages, because python-nest in the chroot needs the glibc and a shell of the target: first glibc with
  `rpm --root`, then the rest from inside the chroot. `classify_sysroot.yml` derives from marker files how far a previous run came, so a run
  can resume. Version 8 additionally converts the rpm database from sqlite to bdb. The state table is in the role README.
- **Per distribution** settings are in `vars/<name><version>.yml`. For a new distribution follow "Adding things" in `tests/README.md`.

### Safe mode and idempotence

- `ansible_tuxifier__safe_mode` (default true) is set in `vars/main.yml` on purpose, so that only an extra var can switch it off. Tasks use
  the internal `__safe_mode`, which `main.yml` also switches off when the install disks have no signatures.
- In safe mode on an existing layout the role writes nothing to `/tuxifier-sysroot`, it only reports.
- A second run must change nothing. The installation tests pass `-e ansible_tuxifier__safe_mode=false`, except where safe mode or an empty
  disk is what they test.

## Conventions

- Role variables are named `ansible_tuxifier__*`, internal ones start with `__`. A change of a public variable also concerns
  `defaults/main.yml`, `meta/argument_specs.yml`, the role README and possibly the host_vars of `tuxifier-playbook`.
- The minimum is ansible-core 2.19 (`meta/runtime.yml`). `ansible-lint` runs with the `production` profile; lines are at most 160 characters.
- Commit subjects start with the area: `Scope: <area>|<message>` (for example `Scope: role|...` or `Scope: tests|...`), or `Docs: ...`.
- Changelog fragments go in `changelogs/fragments/` (antsibull-changelog).
