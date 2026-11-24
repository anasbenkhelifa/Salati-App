# AA Bridge changes (backup)

This folder is not part of Salati. It is a safety copy of the work done on
[AA-Bridge](https://github.com/alimorgaan/AA-Bridge), kept here because that
work had nowhere else on GitHub to live yet.

`aa-bridge-fix-limitations.patch` holds 21 commits on top of AA-Bridge release
1.2.1 (commit `560acbf`). To use it, fork AA-Bridge, then:

```bash
git clone https://github.com/<you>/AA-Bridge && cd AA-Bridge
git checkout -b fix/limitations 560acbf
git am /path/to/aa-bridge-fix-limitations.patch
git push -u origin fix/limitations
```

Once the fork holds the branch, this folder can be deleted.
