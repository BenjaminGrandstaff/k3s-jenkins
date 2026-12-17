# k3s-jenkins

Sets up a single-node [k3s](https://k3s.io) cluster on Fedora and runs Jenkins on
it. Every Jenkins build runs in its own temporary pod. A small Maven repository stores Java
builds.

| File | Purpose |
|---|---|
| `setup.sh` | Installs or updates everything, using Ansible |
| `ansible/group_vars/all.yml` | Settings: versions, hostname, limits, storage |
| `ansible/roles/` | The steps: `k3s`, `jenkins`, `maven` and `jobs` |
| `jenkins-job` | Adds and updates Jenkins jobs from templates |
| `add-jars` | Stores a folder of jars in the Maven repository |
| `templates/` | One file per kind of build |
| `jobs/` | One file per project |
| `tests/` | One small public project per template, and the full install test |
| `Jenkinsfile` | Runs the full install test in Jenkins |

Versions: k3s v1.37.3+k3s1, Jenkins Helm chart 5.15.11, Reposilite 3.6.9. Written for Fedora 45 on x86_64.

## Install

Run this from your normal account. It asks for your sudo password, which only the
k3s part uses:

```sh
./setup.sh
```

The first run installs Ansible into `.venv` in this folder, not system-wide. The
playbook then installs k3s, the SELinux policy and firewalld rules, sets up `kubectl`
for your account, installs Jenkins and the Maven repository, and adds every job in `jobs/`.

It is safe to run again: it changes only what differs from the settings.

```sh
./setup.sh --tags jenkins,maven,jobs   # skip k3s; no password needed
./setup.sh --tags k3s
```

Open a new terminal afterwards so `kubectl` finds the cluster.

Then open http://jenkins.localhost on the same machine and sign in as `admin`:

```sh
kubectl -n jenkins get secret jenkins-admin -o jsonpath='{.data.jenkins-admin-password}' | base64 -d; echo
```

## Jobs from templates

A template describes a kind of build. A job file names a template and a repo, and
overrides only what that project needs.

```sh
./jenkins-job templates
./jenkins-job add my-app -t rust -r https://github.com/me/my-app.git
```

`add` saves the settings in `jobs/my-app.toml`, creates the job and starts its first
build. After that, Jenkins checks the branch for new commits every 5 minutes.
To change a job, edit its file and apply it:

```sh
./jenkins-job render my-app          # preview the pipeline
./jenkins-job apply my-app --build   # update Jenkins and start a build
./jenkins-job apply --all            # update every job
```

Options can also be set when adding a job:

```sh
./jenkins-job add my-lib -t cpp-cmake -r https://github.com/me/my-lib.git -b develop \
  --set memory=8Gi --set 'artifacts=build/*.so' \
  --env 'PACKAGES=zlib-devel boost-devel' --env 'CMAKE_ARGS=-DBUILD_TESTING=ON'
```

### Job and template files

Both use the same format:

```toml
template = "rust"             # job files only
repo = "https://github.com/me/my-app.git"
branch = "main"
memory = "8Gi"
artifacts = "target/release/my-app"

[env]                         # the template's options; add your own too
CARGO_ARGS = "--workspace"

[stages]
Lint = ""                     # empty removes a template stage
Docs = "cargo doc --no-deps"  # new names run after the template's stages
```

| Setting | Default | Meaning |
|---|---|---|
| `image` | from the template | Container the stages run in |
| `cpu`, `memory` | `"2"`, `"2Gi"` | Most CPUs, and memory reserved, per build |
| `artifacts` | none | Files to save from a passing build |
| `timeout_minutes` | `60` | Stop a build that runs longer |
| `poll_minutes` | `5` | How often to check for commits (up to 59); `0` turns it off |
| `keep_builds` | `20` | Builds kept in the history |
| `podman` | `false` | Let the build run Podman; the `image` must contain it |
| `secrets` | none | Table of stage name = ID of a username/password login in Jenkins |
| `jenkinsfile` | none | Run this file from the repo instead of the stages |
| `credentials` | none | Job files only: ID of a Jenkins credential, for private repos |

To add a kind of build, create `templates/NAME.toml` with a `description`, an `image`,
and its `[env]` and `[stages]`. After changing a template, run
`./jenkins-job apply --all` to update the jobs that use it.

### Private repos

Give Jenkins a read-only deploy key, which can read one repo and nothing else:

1. Create a key: `ssh-keygen -t ed25519 -N '' -f deploy-key`
2. Add `deploy-key.pub` to the repo on GitHub, under Settings > Deploy keys, without
   write access.
3. In Jenkins, under Manage Jenkins > Credentials, add an "SSH Username with private key"
   with the username `git`, the private key, and an ID such as `my-app-deploy-key`.
4. Delete both local key files.

In the job file, use the repo's SSH address and that ID:

```toml
repo = "git@github.com:me/my-app.git"
credentials = "my-app-deploy-key"
```

Credentials are stored only in Jenkins. On a new machine, add them again; until then,
jobs that use them fail, including this repo's own `k3s-jenkins` job. For servers other
than GitHub, add their SSH host keys to `jenkins_git_host_keys` in
`ansible/group_vars/all.yml`.

### Test the templates

```sh
./setup.sh test               # every template, about 4 minutes
./setup.sh test rust python   # only these
```

This runs the `ansible/test-templates.yml` playbook. It builds the project in
`tests/NAME.toml` with each template in a temporary Jenkins job, reports the results,
shows the log of anything that failed, and deletes the jobs. Your own jobs are not touched.

Test files use the job file format. Every template needs one, so add
`tests/NAME.toml` when you add a template. To look at a test build in Jenkins afterwards,
run `./jenkins-job test NAME --keep`.

The test projects are other people's public repos. If a test fails and the template has
not changed, check whether the project did.

### Test the whole install

The `Jenkinsfile` in this repo tests everything from scratch. It starts an empty Fedora
virtual machine inside a build pod and, in that machine:

1. runs `./setup.sh`, with SELinux, firewalld and a sudo password;
2. runs it again and fails if anything changes;
3. builds a job, reboots, and checks that everything comes back;
4. tests every build template.

This takes about 10 minutes. Each push is compared with the last commit that passed, and
only what it affects is tested:

| Changed | Tested |
|---|---|
| Only `.md` files | Nothing |
| `templates/`, `tests/`, `jenkins-job` or `ansible/` | Everything |
| Anything else, such as `jobs/` or `setup.sh` | The install, without the build templates |

A build started by hand in Jenkins tests everything.

Your real cluster is not changed. The build reserves 8 GB of memory and needs hardware
virtualization (`/dev/kvm`). Its pod is privileged so that it can open `/dev/kvm`, which
turns off SELinux confinement for that pod; it still runs in a user namespace, where root
is an unprivileged user on the host.

### Java and the Maven repository

[Reposilite](https://reposilite.com) runs at http://maven.localhost, where you can browse
the jars. The `java-maven` and `java-gradle` templates build and test a project, then
publish it. The version in `pom.xml` or `build.gradle` decides where it goes:

| Version | Goes to | Publishing again |
|---|---|---|
| `1.2.0-SNAPSHOT` | `snapshots` | Replaces the previous build |
| `1.2.0` | `releases` | Skipped; a release never changes |

To make a release, push a version without `-SNAPSHOT`, then push the next `-SNAPSHOT`
version.

```sh
./jenkins-job add my-lib -t java-maven -r https://github.com/me/my-lib.git
```

Set `PUBLISH = "false"` under `[env]` to only build and test. For another Java version,
change `image`. Builds can use published jars as dependencies without extra settings, and
`maven-central` keeps a copy of what they download from Maven Central.

**Gradle:** the project's own `./gradlew` is used when it has one. Its build files need no
changes, except that `group` and `version` must be set to publish.

**Jars from a folder:** commit them to the project, for example in `libs/`, and add this to
`build.gradle`:

```groovy
dependencies {
    implementation fileTree(dir: 'libs', include: '*.jar')
}
```

These jars are not listed in what you publish, so projects that use your jar must add them
too. To avoid that, or to share a folder of jars between projects, store them in the Maven
repository once:

```sh
./add-jars com.acme path/to/folder     # files named NAME-VERSION.jar
```

`tool-1.2.jar` can then be used anywhere as `com.acme:tool:1.2`. If such a jar needs other
jars, list those in your project too.

To use the jars on this machine with Maven, put this in `~/.m2/settings.xml`. The mirrors are needed
because Maven blocks plain HTTP by default:

```xml
<settings>
  <mirrors>
    <mirror><id>local-releases</id><mirrorOf>local-releases</mirrorOf><url>http://maven.localhost/releases</url></mirror>
    <mirror><id>local-snapshots</id><mirrorOf>local-snapshots</mirrorOf><url>http://maven.localhost/snapshots</url></mirror>
  </mirrors>
  <profiles><profile><id>local</id><repositories>
    <repository><id>local-releases</id><url>http://maven.localhost/releases</url></repository>
    <repository><id>local-snapshots</id><url>http://maven.localhost/snapshots</url><snapshots><enabled>true</enabled></snapshots></repository>
  </repositories></profile></profiles>
  <activeProfiles><activeProfile>local</activeProfile></activeProfiles>
</settings>
```

Only the template's `Publish` stage is given the publishing login. Any job can ask for it by
naming `maven-publisher` under `[secrets]`, so only add repos you trust. Reading needs no
login: anyone who can reach this machine on the network can download the jars.

To manage the server, sign in on its page as `admin` with this password:

```sh
kubectl -n maven get secret reposilite-admin -o jsonpath='{.data.password}' | base64 -d; echo
```

### C and C++ libraries

The Maven repository stores any file, so it can also hold compiled libraries. Make one
archive per version and platform, because a `.so` or `.dll` only works on the system it was
built for:

```
releases/com/acme/mylib/1.0.0/mylib-1.0.0-fc44-x86_64.tar.gz
```

Put the library, its headers and its CMake config files in the archive. On Windows, include
the `.lib` as well as the `.dll`. CMake downloads it with `FetchContent`, then finds it with
`find_package`.

[opencascade-c-bridge](https://github.com/BenjaminGrandstaff/opencascade-c-bridge) does all
of this: see its `CMakeLists.txt`, the `Package` and `Publish` stages of its `Jenkinsfile`,
and "Use the packaged library" in its README.

The repository has a different address inside Jenkins builds. If the project reads it from a
CMake setting called `BINARIES`, set that in the job file:

```toml
[env]
CMAKE_ARGS = "-DBINARIES=http://reposilite.maven.svc.cluster.local:8080"
```

### Podman and container images

The `container` template builds an image from a Containerfile, optionally runs a
command in it, and saves it as `image.tar.gz`:

```sh
./jenkins-job add my-image -t container -r https://github.com/me/my-app.git \
  --env IMAGE_NAME=my-app --env 'TEST_COMMAND=my-app --version'
podman load -i image.tar.gz      # after downloading it from the job page
```

Any other job can run Podman by setting `podman = true` and an `image` that contains
it, such as `quay.io/podman/stable:latest`.

These pods are not privileged. They run in a user namespace, so root in the build is an
unprivileged user on the host, and SELinux confines them with the `container_engine_t`
type. To use Podman from your own Jenkinsfile, copy the pod settings that
`./jenkins-job render NAME` prints for a Podman job, including `hostUsers: false`.

Nothing is cached between builds, and images are not pushed to a registry.

With the `jenkinsfile` template the repo's own Jenkinsfile decides the image, stages,
limits and polling, so those settings have no effect here.

Deleting a job file does not delete the job; do that in Jenkins. Do not put passwords
in these files: store them as Jenkins credentials.

## Write your own Jenkinsfile

`agent any` gives a basic pod with Java and git. For other tools, name an image:

```groovy
pipeline {
  agent {
    kubernetes {
      defaultContainer 'node'
      yaml '''
spec:
  containers:
  - name: node
    image: node:22-alpine
    command: [sleep]
    args: [infinity]
'''
    }
  }
  stages {
    stage('Build') {
      steps { sh 'node --version' }
    }
  }
}
```

## How it is set up

- The controller runs in the `jenkins` namespace and builds run in `jenkins-agents`.
  Builds cannot read the admin login through Kubernetes, and nothing builds on the
  controller.
- At most 4 build pods run at once. Change this and other settings in
  `ansible/group_vars/all.yml`, then run `./setup.sh` again.

## Limits

- **Machines:** the playbook sets up the machine it runs on, as a single node.
- **Network:** k3s's Traefik proxy listens on ports 80 and 443 on every interface.
  Jenkins uses plain HTTP, so add a real hostname and HTTPS before using it from
  other machines.
- **Backups:** there are none. Jenkins data and published jars are stored on this machine under
  `/var/lib/rancher/k3s/storage`. Job settings in `jobs/` can be reapplied; build
  history cannot.
- **Container images:** use Podman; there is no Docker daemon in build pods.
- **Memory:** a build's `memory` is reserved while it runs. A build waits until that much
  is free, and one that asks for more than the machine has never starts.

## Remove

Removing Jenkins deletes its jobs, build history and any running builds:

```sh
kubectl -n kube-system delete helmchart jenkins
kubectl delete namespace jenkins jenkins-agents
```

Removing the Maven repository deletes every published jar:

```sh
kubectl delete namespace maven
```

Removing k3s deletes the whole cluster and its data:

```sh
sudo /usr/local/bin/k3s-uninstall.sh
for net in 10.42.0.0/16 10.43.0.0/16; do
  sudo firewall-cmd --zone=trusted --remove-source=$net
  sudo firewall-cmd --permanent --zone=trusted --remove-source=$net
done
```
