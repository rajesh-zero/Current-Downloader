#!/usr/bin/env swift
// @raycast.schemaVersion 1
// @raycast.title Send to Current
// @raycast.mode silent
// @raycast.argument1 { "type": "text", "placeholder": "Download URL" }
// @raycast.packageName Current

import AppKit
guard CommandLine.arguments.count == 2, let source = URL(string:CommandLine.arguments[1]),
      ["https","http","magnet"].contains(source.scheme), source.user == nil, source.password == nil else { exit(1) }
var link = URLComponents(string:"currentdl://add")!
link.queryItems = [URLQueryItem(name:"url",value:source.absoluteString)]
guard let request = link.url, NSWorkspace.shared.open(request) else { exit(1) }
