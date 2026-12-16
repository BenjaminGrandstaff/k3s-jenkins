// Tests this repo: installs k3s and Jenkins with setup.sh on an empty Fedora machine,
// then tests every build template there. Your real cluster is not changed.
//
// Only what a push affects is tested; see tests/what-to-test.sh. A build started by
// hand tests everything.
pipeline {
  agent none

  options {
    disableConcurrentBuilds()
    skipDefaultCheckout()
    timeout(time: 60, unit: 'MINUTES')
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  triggers { pollSCM('H/5 * * * *') }

  stages {
    stage('Check what changed') {
      agent any
      steps {
        script {
          def source = checkout(scm)
          def byHand = currentBuild.getBuildCauses('hudson.model.Cause$UserIdCause')
          def lastPassed = byHand ? '' : (source.GIT_PREVIOUS_SUCCESSFUL_COMMIT ?: '')
          env.TO_TEST = sh(script: "tests/what-to-test.sh ${lastPassed}", returnStdout: true).trim()
          echo "To test: ${env.TO_TEST} (compared with: ${lastPassed ?: 'nothing'})"
        }
        stash 'source' // test exactly these files, even if someone pushes meanwhile
      }
    }

    stage('Install on an empty machine') {
      when {
        beforeAgent true // do not start the large pod for nothing
        expression { env.TO_TEST.contains('install') }
      }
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
      environment {
        TEST_TEMPLATES = "${env.TO_TEST.contains('templates')}"
      }
      steps {
        unstash 'source'
        sh 'tests/install-in-vm.sh /tmp/vm'
      }
    }
  }
}
