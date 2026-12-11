// deno test --allow-read supabase/tests/aviation/parse.test.ts  (fixtures saved from the live sources on 11 Dec 2026)
import { assert, assertEquals } from "jsr:@std/assert@1";
import { classify, cleanSweepItem, dmy, hgpRecent, isAviation, monthDate, parseGsa, parseHgpPage, parseIbbi, serialOf, siteTrust } from "../../functions/_shared/av_parse.ts";

const dir = new URL("./fixtures/", import.meta.url);
const read = (f: string) => Deno.readTextFileSync(new URL(f, dir));
const TODAY = "2026-12-11";

Deno.test("GSA: aircraft and aviation parts kept, printers and boats dropped", () => {
  const items = parseGsa(JSON.parse(read("gsa.json")), TODAY);
  const titles = items.map((i) => i.title);
  assert(titles.some((t) => /Cessna U206G/.test(t)), "Cessna U206G");
  assert(titles.some((t) => /C-27J/.test(t)), "C-27J");
  assert(!titles.some((t) => /laser ?jet|designjet|printer|centrifuge|boat/i.test(t)), `no false matches: ${titles.join(" | ")}`);
  const c = items.find((i) => /Cessna U206G/.test(i.title))!;
  assertEquals(c.asset_type, "aircraft");
  assertEquals(c.country, "US");
  assertEquals(c.dedup_key, "U20606755");
  assert(c.official_url.startsWith("https://"));
  assert(c.contact_email && /@/.test(c.contact_email), "contact email");
  assertEquals(items.find((i) => /Tow Bars/i.test(i.title))?.asset_type, "ground_equipment");
});

Deno.test("IBBI: live aviation liquidation notices with dates, reserve and links", () => {
  const items = parseIbbi(read("ibbi_aircraft.html"), TODAY);
  assert(items.length >= 1, "at least one live notice");
  const go = items.find((i) => /Go Airlines/.test(i.seller ?? ""));
  assert(go, "Go Airlines notice");
  assertEquals(go!.closes_on, "2026-12-23");
  assertEquals(go!.country, "IN");
  assertEquals(go!.currency, "INR");
  assert((go!.reserve_price ?? 0) > 40_000_000);
  assert(go!.official_url.startsWith("https://ibbi.gov.in/uploads/"));
  assert(items.every((i) => (i.closes_on ?? i.deposit_deadline ?? "9") >= TODAY), "no past auctions");
});

Deno.test("Heritage Global: aviation sale page parsed", () => {
  const posts = hgpRecent(JSON.parse(read("hgp_list.json")), TODAY);
  const p = posts.find((x) => x.id === "308436")!;
  assert(p, "Aviation Sector Sale is recent");
  const it = parseHgpPage(read("hgp_page.html"), p, TODAY)!;
  assertEquals(it.opens_on, "2027-01-20");
  assertEquals(it.closes_on, "2027-01-21");
  assertEquals(it.country, "US");
  assertEquals(it.contact_email, "cthompson@hgpauction.com");
  assert(/Landing Gear/.test(it.title));
  assertEquals(parseHgpPage(read("hgp_page.html"), p, "2027-02-01"), null, "ended auctions are skipped");
});

Deno.test("helpers", () => {
  assertEquals(dmy("23-12-2026"), "2026-12-23");
  assertEquals(dmy("01-01-1970"), null);
  assertEquals(monthDate("Jan 20th, 2027 – 7:00 am"), "2027-01-20");
  assertEquals(serialOf("Boeing B737-800 aircraft (MSN 35083 - VT-JBG)"), "35083");
  assertEquals(serialOf("2004 Cessna 206H (N226L)"), "N226L");
  assertEquals(classify("Aircraft Boeing B737-800, installed with Engine 1, Engine 2 and APU."), "aircraft");
  assertEquals(classify("Inventory - Aircraft parts"), "parts");
  assertEquals(classify("CFM56-7B engine"), "engine");
  assertEquals(classify("Honeywell 131-9 APU"), "apu");
  assertEquals(classify("Bell 407 helicopter"), "helicopter");
  assert(!isAviation("HP LaserJet 4250 printer"));
  assert(!isAviation("Mutharasapuram land and stock"));
  assert(siteTrust("https://ibbi.gov.in/x.pdf").trusted);
  assert(siteTrust("https://www.gov.uk/government/x").trusted);
  assert(siteTrust("https://www.mod.gov.in/x").trusted);
  assert(siteTrust("https://customs.gov.ae/x").trusted);
  assert(siteTrust("https://www.bankeauctions.com/x").trusted);
  assert(!siteTrust("https://random-aggregator.example/x").trusted);
  assert(!siteTrust("https://news.go.com/x").trusted);
});

Deno.test("sweep items are cleaned and never trusted blindly", () => {
  assertEquals(cleanSweepItem({ title: "Plot of land", official_url: "https://x.gov/1" }), null);
  assertEquals(cleanSweepItem({ title: "ATR 72 aircraft", official_url: "javascript:alert(1)" }), null);
  const it = cleanSweepItem({ title: "ATR 72-500 aircraft MSN 812", official_url: "https://www.customs.gov.ae/auction/1#top", country: "ae",
    closes_on: "2027-01-10", contact_email: "bad", reserve_price: "x" })!;
  assertEquals(it.country, "AE");
  assertEquals(it.asset_type, "aircraft");
  assertEquals(it.contact_email, null);
  assertEquals(it.reserve_price, null);
  assertEquals(it.verified, false);
  assertEquals(it.source_key, "https://www.customs.gov.ae/auction/1");
});

Deno.test("no false matches from medical devices or serial-number wording", () => {
  assert(!isAviation("CIRRUS 5000 HD OCT"));
  assert(isAviation("2015 Cirrus SR22 aircraft"));
  assertEquals(serialOf("Aircraft jacks. Serial Numbers listed below"), null);
});

Deno.test("aggregator listings become unverified leads", () => {
  assertEquals(siteTrust("https://www.controller.com/listing/1").kind, "aggregator");
  assert(!siteTrust("https://www.tenderdetail.com/x").trusted);
  const it = cleanSweepItem({ title: "Cessna 172 aircraft auction", official_url: "https://www.controller.com/listings/1", closes_on: "2027-01-10" })!;
  assertEquals(it.extra, { lead: true });
});

Deno.test("news: only aircraft-sale stories become leads", async () => {
  const { parseGoogleNews, newsRelevant } = await import("../../functions/_shared/av_parse.ts");
  const items = parseGoogleNews(read("gnews.xml"), TODAY);
  const t = items.map((i) => i.title);
  assert(t.some((x) => /ATR 72 and Dash 8/.test(x)), `Bangladesh ATR/Dash 8 scrap sale: ${t.join(" | ")}`);
  assert(!t.some((x) => /Synthetic Aviation Fuel|Watch Auction|fighter jet AMCA/i.test(x)), "no fuel / watch / defence-deal noise");
  assert(items.every((i) => i.verified === false && /^Unverified lead \(news\)/.test(i.verify_note!)));
  assert(newsRelevant("City of Keene auctioning off airplane, salt spreaders"));
});
