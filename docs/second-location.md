# Second shop in the chain: plan

## What changes
Today the app has one database for one shop. A second shop needs every record (products, prices, stock, shifts,
sales, staff, settings, reports) to belong to a shop, so each shop's counts, reports and alerts stay separate,
while the boss and managers can see both.

## How we'll do it (about 2 weeks, without stopping the first shop)
1. Add a `shops` table and a `shop_id` to every table. The current shop becomes shop 1; nothing it has changes.
2. Access rules: staff see only their shop; managers see the shops they manage; the boss sees all.
3. Each shop gets its own product list and prices (copied from shop 1 to start, then edited), its own
   opening stock, float, WhatsApp group and reminder settings.
4. One open shift per shop (today: one open shift in total).
5. The boss overview and reports get a shop switcher and an "all shops" total.
6. Invite links carry the shop, so a new person joins the right shop.
7. Brand per shop (name, logo, address on the PDF) — the same work the white-label plan needs.

Each step is tested on a copy first, then applied while the first shop keeps trading.

## What we need from the owner
- Shop name, address and logo (or the same logo).
- Same products and prices as the first shop? Any extras?
- Opening stock count on day one (a photo of their sheet is enough).
- Staff names, phone numbers and roles; who manages that shop.
- Which WhatsApp group the reports go to.
- Do the two shops ever move stock between them? (Then we add "transfer to the other shop".)
