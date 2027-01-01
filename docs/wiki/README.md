# Wiki source

These files are meant for the wiki of this project. It isn't there yet, so read them here, starting with [Home](Home.md). Keeping them here means wiki changes are reviewed in pull requests, like code.

## Publishing

1. **Once only:** on GitHub, open **Settings**, and turn on **Wikis** under **Features**. Then open the **Wiki** tab, click **Create the first page**, then **Save page**.
2. From the project folder, run:

   ```sh
   ./scripts/publish-wiki.sh
   ```

The script rewrites links for the wiki, copies the images from `docs/assets` and replaces every wiki page with these files. Edit pages here, never on the wiki itself, or the next publish will overwrite your change.

## Pages

| File | Wiki page |
|---|---|
| `Home.md` | Landing page |
| `_Sidebar.md` | Navigation shown on every page |
| `_Footer.md` | Credit shown on every page |
| Everything else | One page each, named after the file |
