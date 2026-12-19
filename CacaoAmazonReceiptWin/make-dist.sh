#!/bin/zsh
# Windows 版の配布物を作る。使い方: ./make-dist.sh [x64|arm64] [--no-build]（省略時は x64）
# Mac 上で cargo-xwin を使ってクロスビルドしてから詰める（--no-build でビルドを飛ばす。
# その場合は src-tauri/target にある前回の exe をそのまま詰めるので、版がずれていないか注意）。
# → ../dist/CacaoAmazonReceipt-<version>-Windows-<arch>-setup.exe（インストーラ）と
#   ../dist/CacaoAmazonReceipt-<version>-Windows-<arch>.zip（exe だけ。展開してそのまま動く）
set -euo pipefail
setopt null_glob
cd "$(dirname "$0")"
arch=x64; build=1
for a in "$@"; do
  case $a in
    x64|arm64) arch=$a ;;
    --no-build) build=0 ;;
    *) echo "使い方: ./make-dist.sh [x64|arm64] [--no-build]"; exit 1 ;;
  esac
done
case $arch in
  x64) triple=x86_64-pc-windows-msvc; note="Intel / AMD の Windows 用" ;;
  arm64) triple=aarch64-pc-windows-msvc; note="ARM 版 Windows 用（Mac の仮想マシンなど）" ;;
esac
ver=$(sed -n 's/.*"version": "\(.*\)",/\1/p' src-tauri/tauri.conf.json | head -1)
rel=src-tauri/target/$triple/release
if (( build )); then
  echo "== $arch をクロスビルド（$ver）"
  PATH="/opt/homebrew/opt/llvm/bin:$PATH" npm run tauri build -- --runner cargo-xwin --target $triple --bundles nsis
fi
# 詰める exe が今の版か確かめる（tauri.conf.json の窓タイトルが埋め込まれている）
if ! LC_ALL=C grep -aqF "Windows 版 $ver" "$rel/cacaoamazonreceiptwin.exe"; then
  echo "exe の版が $ver ではありません（古いビルド）。--no-build を外して作り直してください: $rel"; exit 1
fi
# nsis のフォルダには前の版の setup.exe も残っているので、今の版の名前のものだけを選ぶ
setup=$rel/bundle/nsis/CacaoAmazonReceipt_${ver}_$arch-setup.exe
[[ -f "$setup" ]] || { echo "今の版（$ver）の setup.exe が見つかりません（先にビルド）: $setup"; exit 1; }
mkdir -p ../dist
rm -f ../dist/CacaoAmazonReceipt-*-Windows-$arch-setup.exe ../dist/CacaoAmazonReceipt-*-Windows-$arch.zip
cp "$setup" "../dist/CacaoAmazonReceipt-$ver-Windows-$arch-setup.exe"
tmp=$(mktemp -d)
mkdir "$tmp/CacaoAmazonReceipt"
cp "$rel/cacaoamazonreceiptwin.exe" "$tmp/CacaoAmazonReceipt/CacaoAmazonReceipt.exe"
cat > "$tmp/CacaoAmazonReceipt/README.txt" <<TXT
CacaoAmazonReceipt $ver（Windows 版・$arch: $note）

CacaoAmazonReceipt.exe をダブルクリックで起動します（インストール不要）。
Windows 10 / 11。WebView2 が必要です（Windows 11 と、更新された Windows 10 には入っています）。

最初に開くとき SmartScreen の警告が出たら「詳細情報」→「実行」を押してください（署名していないため）。

Amazon.co.jp の「データのリクエスト」でダウンロードした Your Orders.zip を窓にドラッグし、
年と書類を選んで、領収書を 1 つの PDF にまとめます。ネットワークにはつなぎません。
取り込んだデータは %APPDATA%\com.ictcacao.cacaoamazonreceiptwin に置きます。
https://github.com/ICTCacao/CacaoAmazonReceipt
TXT
(cd "$tmp" && zip -qr "$OLDPWD/../dist/CacaoAmazonReceipt-$ver-Windows-$arch.zip" CacaoAmazonReceipt)
rm -rf "$tmp"
ls -la ../dist/CacaoAmazonReceipt-$ver-Windows-$arch*
