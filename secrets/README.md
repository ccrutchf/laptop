# secrets/

sops-nix encrypted secrets. The encrypted `secrets.yaml` is safe to commit; the
**decryption key never lives here** — it's the post-quantum age identity
`~/.ssh/age-pq.txt`, synced via Nextcloud (see `../.sops.yaml`). Keep this repo **private**.

## One-time setup

1. Generate the key and put its recipient in `../.sops.yaml`:
   ```sh
   age-keygen -o ~/.ssh/age-pq.txt         # ML-KEM-768 + X25519; never commit this
   age-keygen -y ~/.ssh/age-pq.txt         # paste output over age1pq1REPLACE_...
   ```
2. Create the secrets file:
   ```sh
   SOPS_AGE_KEY_FILE=~/.ssh/age-pq.txt sops secrets/secrets.yaml
   ```
   Add these two keys:
   ```yaml
   restic:
       password: <a long random passphrase — encrypts the restic repo>
       rclone-conf: |
           [nextcloud]
           type = webdav
           url = https://YOUR_NEXTCLOUD_HOST/remote.php/dav/files/YOUR_USER/
           vendor = nextcloud
           user = YOUR_USER
           pass = <obscured>      # rclone obscure 'YOUR_NEXTCLOUD_APP_PASSWORD'
   ```
   Generate the obscured password with: `rclone obscure 'app-password'`.
   The app password is created in Nextcloud → Settings → Security (scoped, revocable).
3. Flip `my.backups.enable = true;` in `configuration.nix` and rebuild.

## Bootstrap note (fresh install)

sops can only decrypt once `~/.ssh/age-pq.txt` is present, so restore that key
from Nextcloud **before** the first `switch` with backups enabled — otherwise the
restic secrets won't materialize and the backup service will fail until they do.
