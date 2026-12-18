# SELinux module for Jenkins' git checkouts

On each checkout or SCM poll, the git-client plugin in the Jenkins pod runs
`chcon --type=ssh_home_t` on its temporary SSH key. SELinux denies that relabel for
containers (`container_t`), and each denial raises a setroubleshoot desktop alert. SSH
works without the relabel, so the denial is harmless.

`jenkins_gitclient_chcon` keeps it denied but stops logging it (`dontaudit`). Install with:

    sudo semodule -i jenkins_gitclient_chcon.pp

Remove with `sudo semodule -r jenkins_gitclient_chcon`.
