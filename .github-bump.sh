#!/bin/sh
# Stamp a new version on the page's CSS/JS links so phones load fresh files after each update.
V=$(date +%s)
for f in index.html edris.html view.html; do
  sed -i -E "s#(href=\"css/style\.css)(\?v=[0-9]+)?\"#\1?v=$V\"#; s#(src=\"js/[a-z/]+\.js)(\?v=[0-9]+)?\"#\1?v=$V\"#g" "$f"
done
