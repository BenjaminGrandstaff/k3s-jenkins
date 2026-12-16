// Tests this repo: installs k3s and Jenkins with setup.sh on an empty Fedora machine,
// then tests every build template there. Your real cluster is not changed.
pipeline {
  agent {
    kubernetes {
      defaultContainer 'build'
      // The virtual machine needs /dev/kvm, which only privileged pods can open.
      // hostUsers: false keeps root in the pod an unprivileged user on the host, so
      // its disks and other protected devices stay out of reach. Keep the two together.
      yaml '''
spec:
  hostUsers: false
  automountServiceAccountToken: false
  containers:
  - name: build
    image: registry.fedoraproject.org/fedora:45
    command: [sleep]
    args: [infinity]
    securityContext: {privileged: true, runAsUser: 0}
    resources:
      requests: {cpu: "1", memory: 8Gi}
      limits: {cpu: "8", memory: 8Gi}
'''
    }
  }

  options {
    disableConcurrentBuilds()
    skipDefaultCheckout()
    timeout(time: 60, unit: 'MINUTES')
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  triggers { pollSCM('H/5 * * * *') }

  stages {
    stage('Checkout') {
      steps { checkout scm }
    }
    stage('Install on an empty machine') {
      steps { sh 'tests/install-in-vm.sh /tmp/vm' }
    }
  }
}
