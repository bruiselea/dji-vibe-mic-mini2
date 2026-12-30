#!/bin/zsh
set -eu
cd "${0:A:h:h}"
echo "アプリを終了し、Mini 2 を Bluetooth で接続してください。"
echo "UP と表示されたらリンクボタンを短く2回、2秒以上空けて押してください。"
echo "音声の録音やキーの送信は行いません。"
if swift run Mini2Probe --buttons; then
    echo "音声入力の切り替えを2回認識しました。"
else
    echo "短押しを2回確認できませんでした。接続と上のログをご確認ください。"
fi
read -r '?Return で終了します。'
