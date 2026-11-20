//// Горячие клавиши и клавиатурная навигация.
////
//// Обработчик ставится один раз при старте приложения. Обычные клавиши не
//// перехватываются внутри полей ввода — это проверяется в JS-слое.

pub type Action {
  Palette
  NextItem
  PrevItem
  OpenItem
  EscapePressed
  Section(Int)
  NewDocument
  Approve
  Help
}

@external(javascript, "./keys_ffi.mjs", "install")
pub fn install(on_key: fn(String) -> Nil) -> Nil

/// Переводит клавишу в действие. `None`, если клавиша не назначена.
pub fn action_of(key: String) -> Result(Action, Nil) {
  case key {
    "CtrlK" -> Ok(Palette)
    "/" -> Ok(Palette)
    "j" -> Ok(NextItem)
    "J" -> Ok(NextItem)
    "ArrowDown" -> Ok(NextItem)
    "k" -> Ok(PrevItem)
    "K" -> Ok(PrevItem)
    "ArrowUp" -> Ok(PrevItem)
    "Enter" -> Ok(OpenItem)
    "Escape" -> Ok(EscapePressed)
    "1" -> Ok(Section(1))
    "2" -> Ok(Section(2))
    "3" -> Ok(Section(3))
    "n" -> Ok(NewDocument)
    "N" -> Ok(NewDocument)
    "a" -> Ok(Approve)
    "A" -> Ok(Approve)
    "?" -> Ok(Help)
    _ -> Error(Nil)
  }
}

/// Текст шпаргалки (открывается по «?» в том же оверлее, без кнопок в шапке).
pub fn help_text() -> List(#(String, String)) {
  [
    #("Ctrl+K / /", "командная палитра"),
    #("J / K, ↓ / ↑", "следующая / предыдущая задача"),
    #("Enter", "открыть документ"),
    #("Esc", "закрыть панель или вернуться"),
    #("1 / 2 / 3", "Задачи / Совещания / Отпуска"),
    #("N", "новый документ"),
    #("A", "основное действие по документу"),
    #("?", "эта шпаргалка"),
  ]
}
