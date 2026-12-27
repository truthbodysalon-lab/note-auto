"""毎週の「伸びている記事の型」メモ（article_models/<媒体>.md）を読み、生成プロンプトに足す文を返す。
メモは Mac の定期タスク article-models-weekly が日曜に更新して push する（2026-12-27 masa指示）。
無い・21日より古い・壊れている時は空文字＝従来どおり書く（生成は止めない）。"""
import datetime, os, re

HERE = os.path.dirname(os.path.abspath(__file__))


def block(medium, today=None, max_days=21, limit=2500):
    try:
        text = open(os.path.join(HERE, "article_models", f"{medium}.md"), encoding="utf-8").read()
        day = datetime.date.fromisoformat(re.search(r"更新日: (\d{4}-\d{2}-\d{2})", text)[1])
        if abs(((today or datetime.date.today()) - day).days) > max_days:
            raise ValueError(f"{day} で古い")
        print(f"伸びている記事の型を使用: {medium} {day}")
        return ("\n【今この媒体で伸びている記事の型（毎週の調査。並べ方・長さ・見せ方だけを取り入れる。"
                "他の人の文章・言い回し・実績は写さない。他のルールと食い違う時は他のルールを優先）】\n"
                + text.split("\n", 1)[1].strip()[:limit] + "\n")
    except Exception as e:
        print(f"伸びている記事の型なし（従来どおり）: {medium} {str(e)[:60]}")
        return ""
