#!/bin/zsh
# Mac側：クラウド生成記事を取得→noteに【下書き保存】。
# 【自己修復】①ブラウザ消失は自動で入れ直す ②本当に切れている時だけ通知（原因を取り違えない）
#
# 2026-09-24 改修（17日間の停止事故を受けて）:
#  - session_alive.py のエラーを 2>/dev/null で握り潰していたため、真の原因(ブラウザ消失)が
#    ログに一切残らず「ログイン切れ」と誤通知され続けた。→ 例外内容を必ずログに残す。
#  - 通知は notify.sh(Discord) を直接使う（LINEは恒久禁止）。
export LANG=ja_JP.UTF-8 LC_ALL=ja_JP.UTF-8
export PATH=/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin:$PATH
KIT=/Users/mt112/note-cloud-kit
NA=/Users/mt112/.note-auto
LOG=$KIT/post_local.log
NOTIFY=/Users/mt112/.claude/scripts/notify.sh
echo "" >> $LOG
echo "=== $(date '+%F %T') Mac投稿 ===" >> $LOG

# 0) 自動操作ブラウザの存在を保証（消えていたら自動で入れ直す）
if ! /bin/zsh $NA/ensure_browser.sh "$LOG"; then
  echo "[FATAL] ブラウザ復旧不可のため中止（記事は保持）" >> $LOG
  echo "=== 完了 ===" >> $LOG
  exit 0
fi

# 1) クラウド生成の最新記事を取得（クラウドを正として強制同期）
#    途中で止まったrebaseが残っていたら先に片づける（2026-12-16〜25、これが残って反応データが10日届かなかった）
cd $KIT
if [ -d .git/rebase-merge ] || [ -d .git/rebase-apply ]; then
  echo "[git] 途中で止まったrebaseを片づける" >> $LOG
  git branch -f "backup/stuck-$(date +%Y%m%d-%H%M)" "$(cat .git/rebase-merge/orig-head 2>/dev/null || git rev-parse HEAD)" >> $LOG 2>&1
  git rebase --quit >> $LOG 2>&1
fi
# 通信は30秒進まなければ打ち切って1回やり直す（2026-12-25 19:10、Macが途中で眠って取り込みが1時間固まった）
gnet () { git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 "$@"; }
{ gnet fetch origin >> $LOG 2>&1 || { echo "[git] 取り込みに失敗→10秒後にやり直す" >> $LOG; sleep 10; gnet fetch origin >> $LOG 2>&1; }; } \
  && git checkout -q -f -B main origin/main >> $LOG 2>&1

# 取り込んでからpush。$1=ぶつかった時に残す側（ours=クラウド / theirs=Mac。rebase中は呼び方が逆になる）
# 失敗したら途中の状態を残さない（残すと次の回から全部失敗する）
sync_push () {
  gnet pull -q --rebase -X $1 origin main >> $LOG 2>&1 && gnet push -q origin main >> $LOG 2>&1 && return 0
  if [ -d .git/rebase-merge ] || [ -d .git/rebase-apply ]; then git rebase --abort >> $LOG 2>&1; fi
  return 1
}

# 1.5) クラウドがGeminiの無料枠で書けなかった日は、MacのCodex（ChatGPTサブスク内）で代わりに書く（2026-11-07 masa指示）
#      クラウドは3:17 JST（=UTCの前日）に動きUTC日付で名前を付けるので、Mac実行時（7:10以降）の対象は「前日」
D=$(date -v-1d +%F); filled=""; newfiles=()
fill () {  # $1=フォルダ $2=ファイル名の頭 $3=生成スクリプト
  [ -f "$KIT/articles/$1/$2_${D}_01.md" ] && return 0
  echo "[codex代行] $1 の $D 分が無い→Codexで生成" >> $LOG
  if (cd $KIT && LLM_BACKEND=codex DATE_STR=$D ARTICLE_DIR=articles/$1 /usr/bin/python3 $3 >> $LOG 2>&1) \
     && [ -f "$KIT/articles/$1/$2_${D}_01.md" ]; then
    filled="$filled $1"; newfiles+=("articles/$1/$2_${D}_01.md")
  else
    echo "[codex代行] $1 も失敗" >> $LOG
  fi
}
fill seitai note generate_seitai.py
fill consul mk generate_consul.py
if [ -n "$filled" ]; then
  export GIT_TERMINAL_PROMPT=0
  cd $KIT && git add -- "${newfiles[@]}" \
    && git commit -q -m "generate: $D（Gemini不可のためCodexで代行:${filled}）" -- "${newfiles[@]}" \
    && sync_push ours \
    || echo "[codex代行] push失敗（記事はMacに残っていて下の投稿は続ける）" >> $LOG
  echo "ℹ️ note記事: Geminiの無料枠で生成できなかったため、Codexで代わりに書きました（${filled# }・${D}分）。このあと通常どおり下書き保存します。" | $NOTIFY >> $LOG 2>&1
fi

# 2) アカウントごとに「生死チェック→生きてれば投稿／切れてれば通知して保持」
post_one () {
  local label=$1 glob=$2 jp=$3
  # ★エラーを握り潰さない：例外内容を必ず捕まえてログに残す
  local sess_out sess_rc
  sess_out=$(/usr/bin/python3 $NA/session_alive.py $label 2>&1); sess_rc=$?
  if [ $sess_rc -eq 0 ]; then
    # セッション生存→投稿（溜まった記事も自動で追いつく。dedupで二重投稿なし）
    /usr/bin/python3 $NA/upload.py \
      $NA/profiles/$label "$KIT/articles/$label" "$glob" \
      "$KIT/uploaded_${label}_local.json" $label >> $LOG 2>&1
    rm -f $NA/.dead_$label   # 復活したらフラグ解除（次に切れたら再通知できる）
  else
    # ここに来たら「本当にログインが切れている」ケース。詳細も必ず残す。
    echo "[$label] ⚠️セッション判定NG rc=$sess_rc 詳細: ${sess_out}" >> $LOG
    need_notify=0
    if [ ! -f $NA/.dead_$label ]; then
      need_notify=1
    elif [ -n "$(find $NA/.dead_$label -mtime +3 2>/dev/null)" ]; then
      need_notify=1
      pending=$(ls "$KIT/articles/$label" 2>/dev/null | wc -l | tr -d ' ')
      echo "[$label] 放置3日超（滞留 ${pending}本）→再通知" >> $LOG
    fi
    if [ $need_notify -eq 1 ]; then
      printf '⚠️ note（%s）のログインが切れました。\n\nデスクトップの「noteログイン.command」をダブルクリックして再ログインしてください（完了後、溜まった記事を自動投稿します）。\n\n生成済みの記事は保持しているので失われません。放置中は3日ごとに再通知します。\n\n[診断] %s' "$jp" "${sess_out:0:150}" | $NOTIFY >> $LOG 2>&1
      touch $NA/.dead_$label
    fi
  fi
}

# 整体・コンサルとも「下書き保存」まで（作成は下書きまで）。整体の"公開"は publish_seitai.sh が
# 「画像付き下書きを古い順に1本ずつ」担当（テキスト下書きは画像なし＝公開対象外なので二重公開しない）
post_one seitai "note_*.md" "整体・まぁ"
post_one consul "mk_*.md" "コンサル・高橋雅英"

# 2.5) 新しく下書きにした記事の本文にイメージ画像を2枚入れる（Codex・2026-12-27 masa指示「タイトルの画像だけでイメージしにくい」）
#      画像が作れない日は画像なしのまま（記事は止めない）
for lb in seitai consul; do
  [ -f $NA/.dead_$lb ] && continue
  /usr/bin/python3 $NA/images_new_drafts.py $lb "$KIT/articles/$lb" "$KIT/uploaded_${lb}_local.json" >> $LOG 2>&1 \
    || echo "[$lb] 本文画像の処理でエラー（記事はそのまま）" >> $LOG
done

# 3) コンサル記事の反応データ（PV・スキ・上位記事の書き出し）を取り、クラウドの生成へ渡す（2026-11-07 masa指示）
#    generate_consul.py が insights/consul_insights.json を読んで反応の良い記事を参考に書く。失敗しても前回分で生成は続く
if /usr/bin/python3 $KIT/tools/note_stats.py >> $LOG 2>&1; then
  export GIT_TERMINAL_PROMPT=0
  cd $KIT && git add insights/consul_insights.json \
    && { git diff --cached --quiet || git commit -q -m "insights: $(date +%F) note反応データ" -- insights/consul_insights.json; } \
    && sync_push theirs \
    && echo "[insights] 反応データをpush" >> $LOG \
    || echo "[insights] push失敗（次回の実行で再送）" >> $LOG
else
  echo "[insights] 反応データ取得失敗（前回分で生成を続ける）" >> $LOG
fi

echo "=== 完了 ===" >> $LOG
