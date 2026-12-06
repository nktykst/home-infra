# life_infra

家の Ubuntu 機 `home`（Ryzen / RTX 5060 Ti）のホスト設定。設計の正本は `docs/design.md`。

## 開発の流れ（新規実装・変更はすべてこの順で、Claude が進める）
1. **Issue** を立てる（目的・やること・完了条件）
2. ブランチを切って実装し、**PR** を作る（本文に `Closes #N`、確認した内容、未確認の点）
3. **レビューはサブエージェント**に頼む。実装の文脈を渡さず、diff と設計書を読ませて独立にレビューさせる
4. 指摘があれば直して再レビュー。**レビューが OK で CI も通ったら Claude が merge**（squash）する
5. root 権限が要る作業は Claude が実行できない（sudo にパスワードが要る）。スクリプトにして、ユーザーに別ターミナルで実行してもらう

## 約束
- **このリポジトリは公開する**。個人情報（ユーザー名・ホスト名・IP・生活の時刻・健康や仕事の事情）は `local/`（gitignore）か `CLAUDE.local.md` に置き、repo には雛形 `local.example/` と、それを読み込むコードだけを入れる
- コミット前に `scripts/check-public.sh` が通ること（pre-commit フック: `git config core.hooksPath .githooks`）
- 秘密情報（鍵・トークン・`.env`）はコミットしない
- root 用スクリプトは冪等にする
- 夜間は home の電源が切れている（時刻は `local/power.conf`）
