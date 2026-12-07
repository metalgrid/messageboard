# MessageBoard

A whisper board for World of Warcraft: Forever (Interface 16001).

- **Messages:** Open character and Battle.net conversations.
- **History:** Saved conversations from earlier sessions.
- **LFG:** Conversations that start while your group listing is active, with invite buttons.

## Install

Copy the addon into `Interface/AddOns/MessageBoard`.
The folder must contain `MessageBoard.toc`, `MessageBoard.lua`, and `Bindings.xml`.

MessageBoard uses new saved-variable names. It does not import history or settings from the previous addon.
Your previous saved files remain unchanged. Set the new key binding in the Key Bindings panel.

## Commands

- `/mb`: Open or close the board.
- `/mb reset`: Clear conversation history.
- `/mb debug`: Turn debug output on or off.

Blizzard’s `/r` command still opens the reply target in the board.
The minimap button opens or closes the board. Drag the button to move it.

## Tests

Run `luajit test/mock_test.lua` from the addon folder.
The tests use Warcraft character names as sample data.

## 0.13.7

Rename to MessageBoard, use `/mb`, and replace sample names with Warcraft names.
