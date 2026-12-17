# Android 首次签名 / First Android release signing

正式包必须使用维护者长期保管的密钥；不要用调试证书。正式包与旧预览可并装，
以后用相同密钥覆盖升级。不要把密码或密钥发到聊天、Issue 或提交到仓库。

在你控制的电脑上安装 Python 3.10+、JDK（含 `keytool`）和 GitHub CLI。
用拥有仓库管理权限的 GitHub 账号登录 CLI，再从项目根目录运行：

```powershell
gh auth login --hostname github.com
python tool/provision_android_signing.py
```

脚本会在仓库外创建加密 PKCS#12 文件，输出**公开**签名证书 SHA-256；
密码不显示。提示确认仓库前，把加密文件离线备份，密码另存到自己的密码管理器。
确认后，脚本用标准输入提交 Actions 四项 Secrets 和公开证书指纹变量。
不会上传 APK 或创建 Release。仅生成并备份而不写 GitHub，可加 `--create-only`；
以后重新运行会重用**同一份**加密文件。若首传中断，只用原密钥加
`--retry-upload`，脚本拒绝覆盖另一个已确认的指纹。

维护者完成 [Android 发布证据](android-release-evidence.md) 与
[Windows 发布门禁](../RELEASE_CHECKLIST.md) 后，才运行
[双平台工作流](../.github/workflows/paired-release.yml)。
