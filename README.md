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

## Releases

GitHub Actions tests, packages, and uploads version tags to CurseForge project `1857909`.
The packaged TOC gets its version from the Git tag.
The ZIP contains a `MessageBoard/` folder and the MIT license. It excludes tests and hidden development files.

### One-time setup

1. Create a token in the CurseForge author dashboard.
2. Add it as the GitHub repository secret `CF_API_TOKEN` under **Settings → Secrets and variables → Actions**.
3. Disable any CurseForge packaging webhook to prevent duplicate uploads.

### Publish a release

1. Commit and push the release changes to `main`.
2. Create an annotated version tag:

   ```sh
   git tag -a v0.13.8 -m "MessageBoard 0.13.8"
   ```

3. Push the tag:

   ```sh
   git push origin v0.13.8
   ```

4. Check the **Release** workflow in GitHub Actions.
5. Check file approval in the CurseForge dashboard.

Use a new version tag for each release. Normal branch pushes do not publish files.
Tags with `alpha` or `beta` produce the corresponding release type; other version tags produce releases.
The packager generates a changelog from commits since the previous tag.
Do not rerun a successful upload, because it can create a duplicate file.

## 0.13.7

Rename to MessageBoard, use `/mb`, and replace sample names with Warcraft names.
