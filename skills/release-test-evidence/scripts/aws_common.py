"""検証スクリプトの共通部分の例（AWS・boto3）。読み取り API だけを呼ぶ。

使い方：
  1. EXPECTED_ACCOUNT と REGION を、試験の対象の環境に合わせる。
  2. 各スクリプトの先頭で `s, who = session()` を呼ぶ。
  3. 結果は `emit(who, result)` で標準出力（JSON）に出す。実行者の ARN が付く。

実施環境のアカウントでなければ、実行を止める。これで、本番に対して試験用のスクリプトを
誤って実行することを防ぐ。
"""
import argparse
import json
import sys

import boto3

REGION = "ap-northeast-1"        # 例。環境に合わせて書き換える
EXPECTED_ACCOUNT = "000000000000"  # 例。試験の実施環境のアカウント ID に書き換える


def session():
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile", required=True)
    args = ap.parse_args()
    s = boto3.Session(profile_name=args.profile, region_name=REGION)
    who = s.client("sts").get_caller_identity()
    if who["Account"] != EXPECTED_ACCOUNT:
        sys.exit(f"実施環境のアカウントではない: {who['Account']}（期待 {EXPECTED_ACCOUNT}）")
    return s, who


def emit(who, result):
    print(json.dumps({"caller": who["Arn"], "result": result}, ensure_ascii=False, indent=2, default=str))
