# Repository mirroring

- **Canonical:** `gitlab.demlabs.net` — merge requests, CI, protected branches.
- **Internal mirror:** `git.demlabs` (Forgejo).
- **Public mirror:** `github.com/demlabs-cellframe/<repo>` (over SSH from the internal Forgejo; do not add a second GitHub mirror).

The two internal forges cannot mirror each other directly: the GitLab server
(public) has no route to the internal network, and Forgejo's push mirrors use
`git push --mirror` — they prune and force, which is not safe for a shared
repository. Protected branches are therefore synchronised by
`cf-forgejo-mirror.timer`, an internal puller that runs every two minutes and
only fast-forwards `master` (and `release-6.0` where it exists). A diverged
branch is reported in the journal and left untouched; nothing is ever deleted.

A merge on GitLab reaches the internal Forgejo within two minutes and GitHub
right after; a merge on Forgejo reaches GitLab on the same schedule.
