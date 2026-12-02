# ansible-tuxifier

Description: Partition and install a server from the initramfs built with dracut-incubator

## Dependencies

### ansible-core
ansible-core 2.19 or newer, because the module `serestorecon` uses the module utils of `community.general` 13.0.0 or newer.

The role does not use `package_facts` to read the packages of an already installed system: up to ansible-core 2.20 the rpm backend of that module uses
the rpm python bindings, which look for the database in the python-nest prefix and can not be given the rpm macros. The role runs `rpm -qa` of the
python-nest environment in the chroot with the macros of `ansible_tuxifier__rpm_macros` instead, which works with every ansible-core version.

### Roles
The role [linux-system-roles.storage](https://github.com/linux-system-roles/storage) has to be installed as a role (not as the `fedora.linux_system_roles` collection),
version 1.23.0 or newer. The `requirements.yml` in the root of this repository installs version 1.23.0:
```
ansible-galaxy role install -r requirements.yml
```
This installs `linux-system-roles.storage` in the first directory of the `roles_path` (by default `~/.ansible/roles`), add `-p <dir>` to choose another one.
Alternatively use a git checkout in the `roles_path`
(for example `git clone --branch 1.23.0 https://github.com/linux-system-roles/storage ~/.ansible/roles/linux-system-roles.storage`). It is not a collection,
so it can not be listed in the `dependencies` of `galaxy.yml` (`ansible-galaxy collection build` rejects a role name there); `galaxy.yml` names it in a comment and points to `requirements.yml`.

>[!IMPORTANT]
>The version matters. `tuxifier` needs release `1.23.0` or newer of the role.
>If the checkout is linked or bind mounted into the `roles_path`, check that the link is still there after a reboot.

## Supported distributions

| ansible_tuxifier__distribution | versions | status                                                                                                                  |
|--------------------------------|----------|-------------------------------------------------------------------------------------------------------------------------|
| Rocky Linux                    | 8, 9, 10 | installed in the BIOS and UEFI test VMs                                                                                 |
| AlmaLinux                      | 9, 10    | installed in the BIOS and UEFI test VMs                                                                                 |
| RHEL                           | 8, 9, 10 | installed in the BIOS and UEFI test VMs, from a local mirror (`ansible_tuxifier__installdistribution.repo` is required) |
| Fedora                         | 38, 44   | installed in the BIOS and UEFI test VMs                                                                                 |

The version of a distribution is the major version, given as a string (`ansible_tuxifier__installdistribution.version: "9"`).

### Initramfs image generation
For using `tuxifier`, the machine has to be booted using an initramfs image with the [dracut-incubator](https://github.com/geertsky/dracut-incubator) module included.
See: the [dracut-incubator](https://github.com/Geertsky/dracut-incubator) git repository for the steps to create the initramfs.

## Role Variables
### host_vars

| Variable                                          | Type | Description                                                                                                                                                                                                                                                                                                                                                          |
|---------------------------------------------------|------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `ansible_tuxifier__installdisk`                   | list | The storage of the install target: a list of `storage_pools` exactly as accepted by the [linux-system-roles.storage](https://github.com/linux-system-roles/storage) role (`type: partition` or `lvm`). `mount_point`s are given as seen from the installed system (`/`, `/boot`, `/boot/efi`); tuxifier prepends them with `/tuxifier-sysroot` for the storage role. |
| `ansible_tuxifier__installdisk_boot_disk`         | str  | The disk to install the boot loader on. Optional. Defaults to the disk of the `partition` pool with the volume mounted at `/boot`, or else at `/boot/efi`.                                                                                                                                                                                                           |
| `storage_disklabel_type`                          | str  | Variable of the storage role, e.g. `gpt`. Can be set in the host_vars as usual.                                                                                                                                                                                                                                                                                      |
| `ansible_tuxifier__installdistribution`           | dict | Dict describing the distribution to be installed.                                                                                                                                                                                                                                                                                                                    |
| `ansible_tuxifier__installdistribution.name`      | str  | The name of the distribution. The combination `name` and `version` corresponds to the distribution file in `vars/`                                                                                                                                                                                                                                                   |
| `ansible_tuxifier__installdistribution.version`   | str  | The version of the distribution. The combination `name` and `version` corresponds to the distribution file in `vars/`                                                                                                                                                                                                                                                |
| `ansible_tuxifier__installdistribution.repo`      | dict | Optional dict describing an override for the `repo` described in the `vars/` for the combination of `name` and `version` of this `ansible_tuxifier__installdistribution`                                                                                                                                                                                             |
| `ansible_tuxifier__installdistribution.repo.type` | str  | Type of the repository URL. Either `metalink`, `mirrorlist` or `baseurl`                                                                                                                                                                                                                                                                                             |
| `ansible_tuxifier__installdistribution.repo.url`  | str  | URL for the repository. This should be a BaseOS repository.                                                                                                                                                                                                                                                                                                          |
| `ansible_tuxifier__rootpw`                        | str  | The root password for the installed OS. Should be set in a vault...                                                                                                                                                                                                                                                                                                  |
> :warning:
The storage is managed by the [linux-system-roles.storage](https://github.com/linux-system-roles/storage) role. The role runs in safe mode
by default ([ansible_tuxifier__safe_mode](#ansible_tuxifier__safe_mode)): the run fails when existing partitions, volume groups or
filesystems on the disks specified by `ansible_tuxifier__installdisk` do not match the layout, and on a layout that exists already
nothing is installed. Only disks without any signature are installed without extra options. With `-e ansible_tuxifier__safe_mode=false`
existing partitions, volume groups and filesystems that do not match the layout are removed without asking for confirmation, and
`ansible_tuxifier__reinstall: true` (which needs safe mode off) wipes the disks first!!!

`ansible_tuxifier__installdisk` is passed as `storage_pools` to the storage role, so everything that role supports for partition and LVM pools
can be used. The storage role needs `python3-blivet` and its dependencies in the initramfs; its checks `blivet_available`,
`packages_installed` and `cryptsetup_services` are skipped (`storage_skip_checks`).

The storage role is called once, inside the private namespace of `/tuxifier-sysroot`, with the pools in the order listed. A pool
that uses a partition (`disks: [/dev/vda4]`) has to be listed after the `partition` pool that creates it. The member disks of
the pools with a `raid_level` are assembled first (`mdadm --incremental`), because the initramfs does not assemble md arrays,
and the existing volume groups of `ansible_tuxifier__installdisk` are activated. The storage role does neither, and would otherwise create the
arrays and format the logical volumes again on every run.

Tuxifier prepends every `mount_point` of `ansible_tuxifier__installdisk` with `/tuxifier-sysroot` (`/` becomes `/tuxifier-sysroot`) before it hands
the pools to the storage role. The storage role mounts the filesystems there, parents before children, so the order of the
pools and volumes does not matter, and writes them to the `/etc/fstab` of the initramfs.

The `/etc/fstab` of the installed system, `/tuxifier-sysroot/etc/fstab`, is a copy of that file without the `/tuxifier-sysroot`
prefix. It has an entry for every volume with a `mount_point` and for every swap volume, identified as the storage role
reports them, normally by `UUID=`. The file is written as a whole on every run, so manual changes to it are lost.

The `name` of a volume in a `partition` pool is its partition number (`"1"`, `"2"`, ...). Tuxifier uses it to find the partition
of the boot loader.

For the boot loader of a BIOS system the boot disk needs a `partition` pool with a volume with `fs_type: biosboot`, grub is
installed in that partition. Without one, grub is installed in the gap after the MBR.

For the boot loader of an EFI system the boot disk needs a `partition` pool with a volume with
`fs_type: efi`; its `name` is used as the partition number of the boot entry created with `efibootmgr`.

#### Encrypted volumes and RAID

Volumes with `encryption: true` and `encryption_password` become LUKS devices, and an `lvm` pool with `raid_level` (plus the
optional `raid_device_count`, `raid_spare_count`, `raid_metadata_version` and `raid_chunk_size`) is created on an md RAID array
of its `disks`. The initramfs needs the dracut modules `crypt` and `mdraid` for this (These are included as dependency of dracut-incubator), and the installed system the packages
`cryptsetup` and `mdadm` (part of `minimalpackages`).

After the storage is created and before the minimal install, tuxifier looks at the device facts and writes in
`/tuxifier-sysroot`:
* `/etc/crypttab`, with an entry `luks-<uuid> UUID=<uuid> none <ansible_tuxifier__crypttab_options>` per LUKS device,
* `/etc/mdadm.conf`, with an `ARRAY` line per md array.

The `crypttab` key field is `none`: the passphrase is asked at boot. Add `nofail` to `ansible_tuxifier__crypttab_options` and to the
`mount_options` of the volume to let the boot continue without the encrypted volume.

`encryption_password` is stored in the LUKS header and is visible in the host_vars, so keep it in a variable in an Ansible Vault:
```
luks_passphrase: !vault |
  $ANSIBLE_VAULT;1.1;AES256
  ...
ansible_tuxifier__installdisk:
  - name: vg.data
    type: lvm
    disks: [/dev/vdb, /dev/vdc]
    raid_level: raid1
    raid_device_count: 2
    volumes:
      - name: secure
        size: 1GiB
        fs_type: ext4
        encryption: true
        encryption_password: "{{ luks_passphrase }}"
        mount_point: /secure
        mount_options: defaults,nofail
```
Working examples are in the `tuxifier-playbook` host_vars `rocky9-uefi-raid1.yml`, `rocky9-uefi-luks.yml` and `rocky9-uefi-raid1-luks.yml`.

#### Example ansible_tuxifier__installdisk:
```
storage_disklabel_type: gpt
ansible_tuxifier__installdisk:
  - name: /dev/vda
    type: partition
    disks: [/dev/vda]
    volumes:
      - name: "1"
        size: 1MiB
        fs_type: biosboot

      - name: "2"
        size: 1GiB
        fs_type: ext4
        fs_label: boot
        fs_create_options: "-O ^orphan_file"
        mount_point: /boot
        mount_options: defaults

      - name: "3"
        size: 1GiB
        fs_type: efi
        fs_label: EFI
        mount_point: /boot/efi
        mount_options: "umask=0077,shortname=winnt"

      - name: "4"
        size: "0"     # the rest of the disk
        fs_type: lvmpv

  - name: vg.rh
    type: lvm
    disks: [/dev/vda4]
    volumes:
      - name: swap
        size: 512M
        fs_type: swap
        fs_label: swap

      - name: root
        size: 100%
        fs_type: ext4
        fs_label: root
        fs_create_options: "-O ^orphan_file"
        mount_point: /
        mount_options: defaults
```

#### example ansible_tuxifier__installdistribution
```
ansible_tuxifier__installdistribution:
  name: rocky
  version: "9"
  repo:
    type: mirrorlist
    url: https://mirrors.rockylinux.org/mirrorlist?arch=x86_64&repo=BaseOS-9&country=ch
```
_`repo` is optional but defaults to the general mirrorlist of the distribution. For RHEL it is required: RHEL mirrors are not public, the default is the placeholder `<rhel mirror url>`; give the `baseurl` of the BaseOS repository of your mirror. An added `country=` can improve download speed and reliability._

_Downloads of rpm are aborted after five minutes and retried._

## Optional variables

Below the list of Optional `host_vars`, followed by more extensive explanation and an example for each.

| Variable                                 | Type | Description                                                                                                                                                                              |
|------------------------------------------|------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `ansible_tuxifier__root_authorized_keys` | list | A list of ssh pub keys to be added to the `authorized_keys` file of the root user. This list is added to the list off ssh keys of [dracut-sshd](https://github.com/gsauthof/dracut-sshd) |
| `ansible_tuxifier__strict_selinux`       | bool | Relabel the installed system at the end of the install, see [ansible_tuxifier__strict_selinux](#ansible_tuxifier__strict_selinux). Default `false`. |
| `ansible_tuxifier__serelabel_excludes`   | list | Paths that `ansible_tuxifier__strict_selinux` does not relabel. Default `/proc`, `/sys`, `/dev`, `/local/conda`, `/boot/efi`, `/run`. |
| `ansible_tuxifier__continue_install`     | bool | Continue booting the installed system (`true`) or power off (`false`, default) after the install, see [ansible_tuxifier__continue_install](#ansible_tuxifier__continue_install).         |
| `ansible_tuxifier__reinstall`            | bool | Wipe the install disks before creating the storage layout. Default `false`.                                                                                                              |
| `ansible_tuxifier__safe_mode`            | bool | Default `true`: nothing is destroyed and nothing is written to an existing install. Set it to `false` with `-e` to install on an existing layout, see [ansible_tuxifier__safe_mode](#ansible_tuxifier__safe_mode). |
| `ansible_tuxifier__crypttab_options`     | str  | The options field of the `/etc/crypttab` entries of the LUKS devices. Default `luks`.                                                                                                    |

### ansible_tuxifier__safe_mode

Safe mode is on by default (`true`) and protects what is on the install disks:

- The storage role runs with `storage_safe_mode: true`. When a disk of `ansible_tuxifier__installdisk` holds partitions, volume groups or
  filesystems that are not part of the layout, the run stops.
- When the disks have no signature at all (`wipefs` lists nothing), the storage layout is created and the system is installed. An empty disk
  needs no options.
- When the layout exists already, the role only reports and writes nothing to `/tuxifier-sysroot`: how far the install is (the first
  or the second stage is missing, see [Install of the packages](#install-of-the-packages)), whether the kernel of the running initramfs
  is installed, and whether the distribution in `/tuxifier-sysroot` differs from `ansible_tuxifier__installdistribution`. The report is
  also written to `/tmp/message`. To install on the existing layout, set safe mode off.
- `ansible_tuxifier__reinstall: true` stops the run before the disks are touched, unless safe mode is off.
- `ansible_tuxifier__continue_install: true` fails when safe mode skipped the install and the installed system does not have the kernel of
  the initramfs. The machine is not powered off then.

Set it to `false` to install on an existing layout, to remove what does not match the layout, or to reinstall. The variable is set in `vars/main.yml`,
so it can only be overridden with an extra var (a host_var has a lower precedence):

```
ansible-playbook -e ansible_tuxifier__safe_mode=false ...
ansible-playbook -e ansible_tuxifier__reinstall=true -e ansible_tuxifier__safe_mode=false ...
```

### ansible_tuxifier__reinstall

When `true` (default `false`) the signatures of all disks in `ansible_tuxifier__installdisk` (the disks of the `partition` pools and the whole disks used by other pools) are wiped before the storage is created.
Without it the layout is only made to match, so re-running the role changes nothing. It needs safe mode off, see [ansible_tuxifier__safe_mode](#ansible_tuxifier__safe_mode), and the run
stops before the first disk is touched when it is on. Meant to be passed on the command line:

```
ansible-playbook -e ansible_tuxifier__reinstall=true -e ansible_tuxifier__safe_mode=false ...
```

### ansible_tuxifier__crypttab_options

The options field written to `/etc/crypttab` for every LUKS device of `ansible_tuxifier__installdisk` (default `luks`), for example `luks,nofail`.
See [Encrypted volumes and RAID](#encrypted-volumes-and-raid).

### ansible_tuxifier__root_authorized_keys
The `ansible_tuxifier__root_authorized_keys` variable is a list of public ssh keys that are added for the root user of the installed system. This list is added to the authorized_keys that are installed in the initramfs by `dracut-sshd`.

#### Example:

```
ansible_tuxifier__root_authorized_keys:
- 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILsoXSAw7Gfqfk9tMQiAmSLRMXI1jZ/tpOjQ6OMRzd5J rocky@localhost.localdomain'
```

### ansible_tuxifier__strict_selinux
`ansible_tuxifier__strict_selinux: true` (default `false`) makes tuxifier give the files of the installed system their SELinux label at the end of the
install: the files that tuxifier writes, and what the packages and their scriptlets write, would otherwise be `unlabeled_t`, and an installed system
with unlabeled files does not boot properly. It does not enable or disable SELinux; that is up to the installed packages (`selinux-policy-targeted`)
and their configuration. It does nothing in safe mode.

How it works: after the post install, the last change of the role in the installed system, the module `geertsky.tuxifier.serestorecon`
(`plugins/modules/serestorecon.py`) runs in the chroot with the python of python-nest, which has the SELinux bindings (`libselinux`). It walks `/` of
the installed system, including the other filesystems mounted below it, and restores the complete context (`context: full`) of every path whose label
differs from the policy of the installed system (`SELINUXTYPE` in `/etc/selinux/config`). No policy has to be loaded for that
(`require_selinux_enabled: false`). The role then reports the number of paths that it has relabeled. The initramfs is built without the dracut module
`selinux` (`dracut -o selinux`), so it does not load the policy of the installed system; the systemd of the installed system loads it at its first
boot. The behaviour follows from that:

- Every path is checked, not only what the run itself changes: a label that differs from the policy is replaced, also one that was set by hand with
  `chcon`. To keep a label, add a rule for it to the policy of the installed system (`semanage fcontext`) or exclude the path.
- Every run with safe mode off relabels, so a repeated run also labels what an interrupted run left behind.
- The role does not look at `SELINUX=` in `/etc/selinux/config`: it also relabels when SELinux is disabled there.
- It works for both values of `ansible_tuxifier__continue_install`: there is no relabel at the first boot, so no extra reboot.
- A path that can not be relabeled fails the run. The machine then stays in the initramfs: it does not continue its boot and does not power off.

`ansible_tuxifier__serelabel_excludes` lists the paths, as the installed system sees them, that are not relabeled, each with everything below it. The
default holds the virtual filesystems and python-nest, which are mounted in `/tuxifier-sysroot` during the install, `/boot/efi` (the vfat of the EFI
system partition has no labels) and `/run` (a tmpfs at boot). The variable replaces the default, so keep these entries when you add a path. On a BIOS
machine the role removes `/boot/efi` from the installed system, whatever the value of `ansible_tuxifier__strict_selinux`.

### ansible_tuxifier__continue_install
With the `ansible_tuxifier__continue_install` host_var (default `false`) we can control what should happen after the minimal install is finished.<br>
Either:
* `false`: power off the machine and wait for the admin to detach the initramfs to boot the freshly installed system.
* `true`: tell dracut to continue its normal flow of operation and finish the boot of the freshly installed system. After the boot is finished, we can continue our setup using Ansible.

Both are done by `continue_install.yml`: it creates `/tmp/ansible-finished`, which lets the initramfs continue its boot, and for the
power off it first installs a `pre-pivot` hook that runs `systemctl poweroff`.

`ansible_tuxifier__continue_install: true` needs the same kernel version in the freshly installed system as the one running the initramfs.
For this, the currently active kernel version, the one used to boot the initramfs, is added to the kernel package in the `minimalpackages` list of the `ansible_tuxifier__distribution` var.
Tuxifier checks that `/boot/vmlinuz-<running kernel>` exists in the installed system. When it does not, the machine is powered off as if
`ansible_tuxifier__continue_install` was `false`. In safe mode (see [ansible_tuxifier__safe_mode](#ansible_tuxifier__safe_mode)) the run fails instead, without a power off,
when the install was skipped and the correct kernel version is not installed.

This can cause the `geertsky.tuxifier.generate_minimal_install_info` module to fail in resolving the URLs to the `minimalpackages` when the major version of the distribution used to generate the initramfs is not the same as the major version of the distribution that is being installed.
Additionally, it can be that the kernel version used to generate the initramfs is not the latest available for this distribution. When that happens it means that the installation performed is not the latest available.

## Install of the packages
The packages of `ansible_tuxifier__distribution.minimalpackages` are installed in two stages, because the python, `rpm` and `curl` of python-nest are bind mounted in the
chroot but link to the glibc of the distribution and need a shell there:

1. The glibc packages of the distribution and what they need (a shell among them) are installed from the namespace with the `rpm` of python-nest and `--root`.
2. In the chroot, `rpm -qa` of python-nest tells which packages are missing, and they are installed from inside the chroot.

`/proc`, `/sys` and `/dev` have to be mounted in the chroot before python-nest runs there, the role does that when it mounts `/tuxifier-sysroot`.

A run starts from what a previous run left, which `tasks/classify_sysroot.yml` finds out from the existence of `/bin/sh` (first stage done), `/usr/bin/rpm` (second stage
reached the `rpm` package) and the rpm database files, together with the major version of the distribution:

| /bin/sh | /usr/bin/rpm | `Packages` (bdb) | `rpmdb.sqlite` | Version 8                               | Version 9 and 10                   |
|---------|--------------|------------------|----------------|-----------------------------------------|------------------------------------|
| no      | no           | no               | no             | empty, first stage                      | empty, first stage                 |
| no      | no           | no               | yes            | first stage was interrupted, again      | first stage was interrupted, again |
| yes     | no           | no               | yes            | first stage done                        | first stage done                   |
| yes     | yes          | no               | yes            | second stage done, convert the database | complete                           |
| yes     | yes          | yes              | no             | complete                                | inconsistent                       |
| yes     | yes          | yes              | yes            | inconsistent                            | inconsistent                       |

Every other combination is inconsistent and stops the run, use `ansible_tuxifier__reinstall`. The files tell how far the install is, not if it is complete: the packages that are missing are
always installed from the result of `rpm -qa`.

The `rpm` of python-nest writes a sqlite database. The `rpm` of version 8 uses bdb, reads a sqlite database but does not write one, and uses it as long as one exists.
It is written by the `rpm` that can: python-nest for sqlite, the `rpm` of the distribution once the database is bdb. On version 8 the sqlite database is therefore converted when
the second stage is done: the `rpm` of the distribution exports it, the sqlite database is moved to `/var/lib/rpm-sqlite`, and the `rpm` of the distribution imports the export into a
new `/var/lib/rpm`. The old database can not stay in `/var/lib/rpm` for that. When the new database lists the same packages, removing `/var/lib/rpm-sqlite/rpmdb.sqlite` finishes the conversion; when
anything fails before that the old database is put back. A run that finds a conversion that was interrupted puts the old database back and starts again, or removes what is left of the old directory.

## role vars
In the role a number of variables are defined in different var files.
### main.yml

| Variable                               | Type | Description                                                                                                                                                                                                                                                 |
|----------------------------------------|------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| ansible_interpreter_python_fallback    | list | The `ansible_interpreter_python_fallback` var is extended with the python interpreter of the python-nest environment available in the initramfs                                                                                                             |
| ansible_tuxifier__rpm_directory_macros | dict | The rpm macros whose value is a directory, as macro name and path, for example `_dbpath: /var/lib/rpm`. These directories are created in `/tuxifier-sysroot`.                                                                                               |
| ansible_tuxifier__rpm_other_macros     | dict | The other rpm macros, for example the `curl` that rpm uses to download packages (retried, and aborted after five minutes per download with `--max-time=300`).                                                                                               |
| ansible_tuxifier__rpm_macros           | dict | The rpm macros defined for the rpm commands executed by `tuxifier`: `ansible_tuxifier__rpm_directory_macros` and `ansible_tuxifier__rpm_other_macros` together. They are also written to `/root/.rpmmacros` in the chroot while the packages are installed. |
| ansible_tuxifier__virtual_filesystems  | list | The list of virtual filesystems mounted in the `/tuxifier-sysroot` for the installation.                                                                                                                                                                    |

### Distribution vars: `<name><version>.yml`

The distribution variables are set in a file named after the `name` and `version` of `ansible_tuxifier__installdistribution`, so for rocky 9 it is `rocky9.yml`.
In such a distribution file the following variable are set:
| Var                                                 | Type | Value                                                                                                                                                                             |
|-----------------------------------------------------|------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| ansible_tuxifier__distribution                      | dict | The distribution dict describes the distribution to install.                                                                                                                      |
| ansible_tuxifier__distribution.name                 | str  | The `name` of the distribution.                                                                                                                                                   |
| ansible_tuxifier__distribution.version              | str  | The `version` of the distribution.                                                                                                                                                |
| ansible_tuxifier__distribution.arch                 | str  | The `architecture` to install.                                                                                                                                                    |
| ansible_tuxifier__distribution.efi_vendor_dir       | str  | The directory below `EFI/` on the ESP with the boot loader of the distribution (e.g. `redhat`, `rocky`, `almalinux`, `fedora`).                                                   |
| ansible_tuxifier__distribution.efi_loader           | str  | The file name of the shim EFI binary in `ansible_tuxifier__distribution.efi_vendor_dir` (e.g. `shimx64.efi`).                                                                     |
| ansible_tuxifier__distribution.efi_entry_regex      | str  | A regular expression with one group that captures the path of the loader in a line of `efibootmgr -v`; the output format depends on the `efibootmgr` version of the distribution. |
| ansible_tuxifier__distribution.grub_cfg             | str  | The path of the grub configuration read at boot, relative to the root of the installed system.                                                                                    |
| ansible_tuxifier__distribution.grub_cfg_full_on_esp | bool | Optional. Only version 8 sets it (`true`): the `grub.cfg` on the EFI system partition is the full configuration.                                                                  |
| ansible_tuxifier__distribution.minimalpackages      | list | Optional. Replaces the common list of packages of `vars/main.yml` (version 8 has its own).                                                                                        |
| ansible_tuxifier__distribution.repo                 | dict | The `repo` dictionary describes the repository where the packages can be retrieved.                                                                                               |
| ansible_tuxifier__distribution.repo.type            | str  | The `type` of URL used for this repository.                                                                                                                                       |
| ansible_tuxifier__distribution.repo.url             | str  | The `url` to the repository. For RHEL the placeholder `<rhel mirror url>`: set `ansible_tuxifier__installdistribution.repo`.                                                      |
| ansible_tuxifier__gpg_key                           | str  | The path to the GPG key relative to the `files/` directory to verify the validity of the rpms.                                                                                    |


### Example host_vars

```
ansible_tuxifier__installdistribution:
  name: rocky
  version: "9"

ansible_tuxifier__root_authorized_keys:
  - 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOm4c78woS/1JU/A+jeAuKjuThZSH7qUbzuS+ldogq2v geert@clt-mgt05'

ansible_tuxifier__strict_selinux: true # Relabel the installed system at the end of the install

ansible_tuxifier__continue_install: false # When true, then it needs kernel version == installed kernel version. This is forced by tuxifier.

ansible_tuxifier__rootpw: rootpw
storage_disklabel_type: gpt
ansible_tuxifier__installdisk:
  - name: /dev/vda
    type: partition
    disks: [/dev/vda]
    volumes:
      - name: "1"
        size: 1MiB
        fs_type: biosboot
      - name: "2"
        size: 1GiB
        fs_type: ext3
        fs_label: boot
        fs_create_options: "-O ^orphan_file"
        mount_point: /boot
      - name: "3"
        size: "0"
        fs_type: lvmpv

  - name: vg.rh
    type: lvm
    disks: [/dev/vda3]
    volumes:
      - name: swap
        size: 512M
        fs_type: swap
        fs_label: swap
      - name: root
        size: 100%
        fs_type: ext4
        fs_label: root
        fs_create_options: "-O ^orphan_file"
        mount_point: /
```

## License

EUPL 1.2

## Author Information

Geert Geurts `<geert@verweggistan.eu>`
