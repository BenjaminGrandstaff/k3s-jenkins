# k3s-jenkins

Sets up a single-node [k3s](https://k3s.io) cluster on Fedora and runs Jenkins on
it. Every Jenkins build runs in its own temporary pod.

| File | Purpose |
|---|---|
| `install-k3s.sh` | Installs k3s, the SELinux policy, firewalld rules and your kubeconfig |
| `install-jenkins.sh` | Creates the admin login and installs or updates Jenkins |
| `jenkins.yaml` | Jenkins settings, applied through k3s's built-in Helm controller |

Versions: k3s v1.37.3+k3s1, Jenkins Helm chart 5.15.11. Written for Fedora 45 on x86_64.

## Install

```sh
sudo ./install-k3s.sh
export KUBECONFIG=~/.kube/config   # use the path the script prints; add to your shell profile
./install-jenkins.sh
```

Then open http://jenkins.localhost on the same machine and sign in as `admin`:

```sh
kubectl -n jenkins get secret jenkins-admin -o jsonpath='{.data.jenkins-admin-password}' | base64 -d; echo
```

## Build in a pod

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
  `jenkins.yaml`, then run `./install-jenkins.sh` again.

## Limits

- **Network:** k3s's Traefik proxy listens on ports 80 and 443 on every interface.
  Jenkins uses plain HTTP, so add a real hostname and HTTPS before using it from
  other machines.
- **Backups:** there are none. Jenkins data is stored on this machine under
  `/var/lib/rancher/k3s/storage`, and Jenkins jobs are not part of this repo.
- **Container images:** build pods have no Docker daemon, so `docker build` does not work.

## Remove

Removing Jenkins deletes its jobs, build history and any running builds:

```sh
kubectl -n kube-system delete helmchart jenkins
kubectl delete namespace jenkins jenkins-agents
```

Removing k3s deletes the whole cluster and its data:

```sh
sudo /usr/local/bin/k3s-uninstall.sh
for net in 10.42.0.0/16 10.43.0.0/16; do
  sudo firewall-cmd --zone=trusted --remove-source=$net
  sudo firewall-cmd --permanent --zone=trusted --remove-source=$net
done
```
