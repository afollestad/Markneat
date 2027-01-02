## Locked Notes

- **Never change the notice, `markneat-lock:`, or `MNLOCK1` that locked files start with:** released builds tell a locked file by them, and would take another for a plain file.
- **Change what follows them only under a new `LockHeader` version that still opens `v1`:** files locked before have no other copy.
- **Encrypt only with Apple's frameworks (CryptoKit, CommonCrypto),** or answer `ITSAppUsesNonExemptEncryption` in `iOS/project.yml` anew: it tells the App Store they're all the apps use.
