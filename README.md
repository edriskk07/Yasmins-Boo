# Edris

A private virtual-pet game for two. Yasmin plays at `index.html`; Edris runs his side at `edris.html`.

- Hosting: GitHub Pages (static files, no build step)
- Backend: Supabase (logins, database, game rules in `supabase/edris_game_setup.sql`)
- `js/config.js` holds the Supabase URL and publishable key. These are public by design;
  the database only lets your two logins read anything, and every change goes through the game's rules.

Balancing lives in the `catalog` table in Supabase: change a price, pay or timer there, no code changes needed.
