#!/usr/bin/env bash
# 当 github.com:443 不通（git push 被阻断）时，改用 api.github.com 建 commit 并强更 ref。
# 做法：把本地 HEAD 的完整 tree 逐文件上传成 blob → 建 tree（不带 base_tree）→ 建 commit（parent=远端 main）→ PATCH ref(force)。
# 这样不依赖本地是否握有远端对象，远端内容永远等于本地 HEAD 的内容。
# 用法: bash push_api.sh ["commit message"]
set -euo pipefail
cd "$(dirname "$0")"
WORK=$(pwd -W)
GH="$HOME/AppData/Local/hermes/tools/gh/gh.exe"
if [ ! -x "$GH" ]; then GH="/c/Program Files/GitHub CLI/gh.exe"; fi
if [ ! -x "$GH" ]; then GH=$(command -v gh || true); fi
[ -x "$GH" ] || { echo "gh not found (tried hermes tools, Program Files, PATH)" >&2; exit 5; }
if [ -z "${GH_TOKEN:-}" ]; then
  GH_TOKEN=$(GCM_INTERACTIVE=never bash -c "printf 'protocol=https
host=github.com

' | git credential fill" 2>/dev/null | sed -n 's/^password=//p')
  export GH_TOKEN
fi
REPO="dapeng3369-jpg/jiaxing-kezhang"
MSG="${1:-$(git log -1 --format=%s)}"

BASE=$("$GH" api "repos/$REPO/git/ref/heads/main" --jq .object.sha)
echo "remote base=$BASE  local HEAD=$(git rev-parse HEAD)"
# 安全闸：本地若不含远端最新提交，拒绝用本地树覆盖（防别的机器已发的动态被冲掉）
if ! git merge-base --is-ancestor "$BASE" HEAD 2>/dev/null; then
  echo "REFUSE: local HEAD 不包含远端 main($BASE)，先 pull --rebase 合并，不强制覆盖" >&2
  exit 7
fi

ENTRIES=""
while IFS=$'\t' read -r meta path; do
  set -- $meta
  mode="$1"; type="$2"; sha="$3"
  [ "$type" = "blob" ] || continue
  B64=$(git cat-file -p "$sha" | base64 -w0)
  printf '{"content":"%s","encoding":"base64"}' "$B64" > "$WORK/.gh_tmp_blob.json"
  NEW=$("$GH" api "repos/$REPO/git/blobs" -X POST --input "$WORK/.gh_tmp_blob.json" --jq .sha)
  ENTRIES="$ENTRIES{\"path\":\"$path\",\"mode\":\"$mode\",\"type\":\"blob\",\"sha\":\"$NEW\"},"
  echo "blob $path -> $NEW"
done < <(git -c core.quotepath=false ls-tree -r HEAD)

ENTRIES="${ENTRIES%,}"
printf '{"tree":[%s]}' "$ENTRIES" > "$WORK/.gh_tmp_tree.json"
TREE=$("$GH" api "repos/$REPO/git/trees" -X POST --input "$WORK/.gh_tmp_tree.json" --jq .sha)
echo "tree=$TREE  (local $(git rev-parse HEAD^{tree}))"

A_NAME=$(git log -1 --format=%an); A_EMAIL=$(git log -1 --format=%ae); A_DATE=$(git log -1 --format=%aI)
C_NAME=$(git log -1 --format=%cn); C_EMAIL=$(git log -1 --format=%ce); C_DATE=$(git log -1 --format=%cI)
printf '{"message":"%s","tree":"%s","parents":["%s"],"author":{"name":"%s","email":"%s","date":"%s"},"committer":{"name":"%s","email":"%s","date":"%s"}}' \
  "$MSG" "$TREE" "$BASE" "$A_NAME" "$A_EMAIL" "$A_DATE" "$C_NAME" "$C_EMAIL" "$C_DATE" > "$WORK/.gh_tmp_commit.json"
NEWC=$("$GH" api "repos/$REPO/git/commits" -X POST --input "$WORK/.gh_tmp_commit.json" --jq .sha)
echo "commit=$NEWC"

printf '{"sha":"%s","force":true}' "$NEWC" > "$WORK/.gh_tmp_ref.json"
"$GH" api "repos/$REPO/git/refs/heads/main" -X PATCH --input "$WORK/.gh_tmp_ref.json" --jq .object.sha
rm -f "$WORK"/.gh_tmp_*.json
echo "pushed via API: $MSG"
