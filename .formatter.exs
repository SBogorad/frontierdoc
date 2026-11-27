[
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"],
  # Строки в стиле проекта: длинные русские названия и heredoc-документация.
  line_length: 120,
  # Gleam-генерированный код и deps не входят (inputs выше уже это исключают).
  import_deps: [],
  locals_without_parens: []
]
