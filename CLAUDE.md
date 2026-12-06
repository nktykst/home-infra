# home-infra

家の Ubuntu 機 `home`（Ryzen / RTX 5060 Ti）のホスト設定。設計の正本は `docs/design.md`。

## 約束
- **このリポジトリは公開する**。個人情報（ユーザー名・ホスト名・IP・生活の時刻・健康や仕事の事情）は `local/`（gitignore）か `CLAUDE.local.md` に置き、repo には雛形 `local.example/` と、それを読み込むコードだけを入れる
- コミット前に `scripts/check-public.sh` が通ること（pre-commit フック: `git config core.hooksPath .githooks`）
- 秘密情報（鍵・トークン・`.env`）はコミットしない
- root 用スクリプトは冪等にする
- 夜間は home の電源が切れている（時刻は `local/power.conf`）
