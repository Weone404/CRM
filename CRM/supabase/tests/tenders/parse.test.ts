// deno test supabase/tests/tenders/parse.test.ts — TenderDetail parsing on small copies of the real page shapes (9 Dec 2026).
import { assertEquals } from "jsr:@std/assert@1";
import { antiForgery, isSignedIn, isoDate, parseDashboard, parseList, parseNotice, rupees } from "../../functions/_shared/td_parse.ts";

const ROW = (n: number, tdr: number, corr = false, close = " Jan 11, 2027 ") => `<div class="row d-none d-md-flex"> <div class="col-md-10"> <div class="mb-1 d-flex align-items-center flex-wrap"> <strong>${n}.</strong> <span class="text-primary text-capitalize ml-1"> hindustan aeronautics limited </span> <span class="badge badge-success ml-4">Live</span> <span class="ml-5 d-inline-flex align-items-center"> <svg><path d="M1"/></svg> <span class="text-primary" title="Tender Location"> Bangalore,Karnataka </span> </span> </div> <div class="mb-2 mobile-no-margin"> <strong>TDR : ${tdr}</strong> ${corr ? '<span class="text-danger fw-bold">Corrigendum :</span> ' : ""}<span> Hawk <b>Aircraft</b> Finishing </span> </div> <div> <a href="#">Tender Document</a> <span class="text-secondary ml-3 tender-id-info" title="Tender ID"> Tender ID: <span class="ml-1 text-dark text-break">GEM/2026/R/784792</span> </span> </div> </div> <div class="col-md-2"> <div class="info-row"><span class="text-primary" title="Tender Value">1.65 Lakh</span></div> <div class="info-row"><span class="text-primary" title="Closing Date">${close}</span></div> <div class="info-row ml-1"> <a href="javascript:void(0);" class="view-tender font-weight-bold text-primary" data-rownumber="${n}"> View Notice </a> </div> </div> </div> <div class="d-md-none tcard-mobile"> <a class="view-tender tcm-btn" data-rownumber="${n}">View Notice</a> </div>`;

Deno.test("list page", () => {
  const html = `<p>Showing 1 of 3 Pages from 149 tenders</p>` + ROW(51, 58776859) + ROW(52, 58783387, true, " Ref Doc. ");
  const p = parseList(html);
  assertEquals([p.pages, p.total, p.rows.length], [3, 149, 2]);
  assertEquals(p.rows[0], { tdr: 58776859, rownumber: 51, authority: "Hindustan Aeronautics Limited", title: "Hawk Aircraft Finishing", corrigendum: false,
    city: "Bangalore", state: "Karnataka", tender_no: "GEM/2026/R/784792", value_text: "1.65 Lakh", value_inr: 165000, closing_date: "2027-01-11" });
  assertEquals([p.rows[1].corrigendum, p.rows[1].title, p.rows[1].closing_date], [true, "Hawk Aircraft Finishing", null]);
});

Deno.test("dashboard, sign-in page", () => {
  const d = `<tbody> <tr> <td>Aviation Equipment</td> <td class="d-none d-md-table-cell">07-01-2027</td> <td> <a class="Fresh_243295" href="/registeruser/indiatenders/243295/1"></a></td></tr>
             <tr> <td>Aircraft</td> <td class="d-none d-md-table-cell">07-01-2027</td> <td> <a href="/registeruser/indiatenders/243537/1"></a></td></tr></tbody><form action="/Account/Logout"></form>`;
  assertEquals(parseDashboard(d), [{ id: 243295, name: "Aviation Equipment", renewal: "2027-01-07" }, { id: 243537, name: "Aircraft", renewal: "2027-01-07" }]);
  assertEquals(isSignedIn(d), true);
  assertEquals(antiForgery(`<form action="/Account/Logon" id="frmLogin" method="post"><input name="LoginID"/><input name="__RequestVerificationToken" type="hidden" value="CfDJ8abc" /></form>`), "CfDJ8abc");
});

Deno.test("notice", () => {
  const n = `<table class="table mb-0 notice-info-table"><tbody>
    <tr> <td style="width:220px;" class="font-weight-bold">TDR</td> <td> 58885457 <input type="hidden" id="HDNOurrefno" value="58885457" /> </td> </tr>
    <tr> <td class="font-weight-bold">Tendering Authority</td> <td>hindustan aeronautics limited</td> </tr>
    <tr> <td class="font-weight-bold">Tender No</td> <td>GEM-2026-B-8357330</td> </tr>
    <tr> <td class="font-weight-bold">EMD</td> <td> <span> INR 100000.0 /- </span> </td> </tr>
    <tr> <td class="font-weight-bold">Tender Value</td> <td> <span>Ref. Document</span> </td> </tr>
    <tr> <td class="font-weight-bold">Tender Category</td> <td>Works</td> </tr></tbody></table>
    <table><tr> <td style="width:250px;" class="font-weight-bold">Publish Date</td> <td>08-12-2026</td> </tr>
    <tr> <td style="width:250px;" class="font-weight-bold">Last Date of Bid Submission</td> <td> 11-01-2027 </td> </tr>
    <tr> <td style="width:250px;" class="font-weight-bold">Information Source</td> <td> <a href="https://eproc.hal-india.co.in/HAL/" target="_blank"> x </a> </td> </tr></table>
    <table><thead><tr><th>Download</th><th>FileName</th><th>File Description</th></tr></thead><tbody>
    <tr> <td> <a target="_blank" href="/RegisterUser/DownloadDocument/58885457?servicetypeid=1&amp;filepath=x"> Download </a> </td> <td>a.docx</td> <td>Tender Documents</td> </tr></tbody></table>`;
  const d = parseNotice(n)!;
  assertEquals([d.tdr, d.authority, d.emd, d.value_inr, d.category, d.publish_date, d.closing_date, d.source_url], [58885457, "Hindustan Aeronautics Limited",
    "INR 100000.0 /-", null, "Works", "2026-12-08", "2027-01-11", "https://eproc.hal-india.co.in/HAL/"]);
  assertEquals(d.documents, [{ name: "a.docx", description: "Tender Documents", path: "/RegisterUser/DownloadDocument/58885457?servicetypeid=1&filepath=x" }]);
});

Deno.test("money and dates", () => {
  assertEquals([rupees("1.65 Lakh"), rupees("2.5 Crore"), rupees("INR 1,00,000.0 /-"), rupees("Ref. Document")], [165000, 25000000, 100000, null]);
  assertEquals([isoDate("Jan 11, 2027"), isoDate("11-01-2027"), isoDate("Ref Doc.")], ["2027-01-11", "2027-01-11", null]);
});
