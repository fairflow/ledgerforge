(* ::Package:: *)
(* LedgerForgeAccounts: micro-entity (FRS 105) LLP accounts and the year-end close, from a GnuCash book.

   Entity-agnostic, like the rest of ledgerforge: every account name, member, rate and judgement
   arrives in a configuration Association (see wolfram/README.md and tests/demo_config.wl).
   Books are read, never written. The year-end close writes a NEW book file.

   Money: figures are exact rationals from the book; whole pounds only for display, where the
   displayed figures are made to cast (every total is the sum of the lines printed above it). *)

BeginPackage["LedgerForgeAccounts`"];

LFLoadBook::usage = "LFLoadBook[file, closingPatterns] reads a GnuCash XML book (gzip or plain), read only.";
LFUnder::usage = "LFUnder[prefix][account] is True for the account and its sub-accounts; prefix may be a list.";
LFBalanceAt::usage = "LFBalanceAt[book, date, pred] is the balance at the end of date (yyyymmdd integer), closing entries included.";
LFActivity::usage = "LFActivity[book, start, end, pred] is the activity in the period, closing entries excluded.";
LFFigures::usage = "LFFigures[book, cfg, start, end, months, prevEnd] computes the exact figures for one period.";
LFWriteJSON::usage = "LFWriteJSON[file, figures] writes the figures, money with two decimal places.";
LFCastDisplay::usage = "LFCastDisplay[cur, prev, opts] gives whole-pound display figures that cast.";
LFFormat::usage = "LFFormat[x] formats whole pounds: '-' for nil, brackets for negatives, thousands separated.";
LFPlainSlots::usage = "LFPlainSlots[cur, prev] gives each figure rounded on its own (to report what casting changed).";
LFStructuralTests::usage = "LFStructuralTests[cur, prev, cfg] checks that hold for any book.";
LFExpectedTests::usage = "LFExpectedTests[cur, prev, disp, expected] checks figures against expected values kept with the books.";
LFCastTests::usage = "LFCastTests[disp, assets, members] checks that the displayed figures cast.";
LFRunTests::usage = "LFRunTests[tests, label] prints each result and returns the number of failures.";
LFBuildHash::usage = "LFBuildHash[files] is the SHA-256 (hex) of the files' bytes, concatenated in order.";
LFRender::usage = "LFRender[weasyprint, template, slots, htmlFile, pdfFile] fills the template and prints the PDF.";
LFCheckPDF::usage = "LFCheckPDF[pdf, pages, mustShow] checks the page count and that every string is in the PDF text.";
LFYearEndClose::usage = "LFYearEndClose[book, start, end, cfg, opts] proposes and writes the year-end transactions to a new book; returns an exit code.";
LFIsoDate::usage = "LFIsoDate[yyyymmdd] gives yyyy-mm-dd.";

Begin["`Private`"];

(* ============================== reading a GnuCash book ============================== *)

local[s_String] := Last@StringSplit[s, ":"];
local[{_, s_String}] := s;
local[_] := None;
kids[XMLElement[_, _, c_]] := Cases[c, _XMLElement];
kids[_] := {};
child[e_, n_] := SelectFirst[kids[e], local[#[[1]]] === n &, Missing["NoChild", n]];
children[e_, n_] := Select[kids[e], local[#[[1]]] === n &];
text[XMLElement[_, _, c_]] := StringTrim@StringJoin[Cases[c, _String]];
text[_] := "";
toQ[s_String] := With[{p = ToExpression /@ StringSplit[s, "/"]}, If[Length[p] == 2, p[[1]]/p[[2]], p[[1]]]];
dateInt[s_String] := FromDigits@StringDelete[StringTake[s, 10], "-"];
gzipQ[f_] := Normal[ReadByteArray[f, 2]] === {31, 139};

LFIsoDate[d_Integer] := DateString[{Quotient[d, 10000], Quotient[Mod[d, 10000], 100], Mod[d, 100]}, "ISODate"];

(* A book: accounts by guid (name, parent, type), full names (root left out), transactions with their
   slot keys, a "closing" flag (book_closing slot or a description matching closingPatterns), and
   splits with exact values. *)
LFLoadBook[f_String, closingPatterns_ : {}] := Module[{xml, book, accts, fullName, guidOf, txns, pat},
  If[FileExistsQ[f <> ".LCK"], Print["Note: ", f, ".LCK exists (GnuCash open?). Reading anyway; nothing is written to the book."]];
  xml = If[gzipQ[f], Import[f, {"GZIP", "XML"}], Import[f, "XML"]];
  book = First@Cases[xml, XMLElement[t_ /; local[t] === "book", _, _], Infinity, 1];
  accts = Association@Map[text@child[#, "id"] -> <|"name" -> text@child[#, "name"], "parent" -> text@child[#, "parent"],
        "type" -> text@child[#, "type"]|> &, children[book, "account"]];
  fullName[id_] := fullName[id] = With[{a = Lookup[accts, id, Missing[]]},
     If[MissingQ[a] || a["type"] === "ROOT", "",
      With[{p = fullName[a["parent"]]}, If[p === "", a["name"], p <> ":" <> a["name"]]]]];
  guidOf = Association[fullName[#] -> # & /@ Keys[accts]];
  pat = Alternatives @@ closingPatterns;
  txns = Map[Function[t, Module[{desc = text@child[t, "description"], keys},
       keys = Cases[child[t, "slots"], XMLElement[k_ /; local[k] === "key", _, {s_String}] :> StringTrim[s], Infinity];
       <|"date" -> dateInt@text@child[child[t, "date-posted"], "date"],
         "description" -> desc, "keys" -> keys,
         "closing" -> (MemberQ[keys, "book_closing"] || (closingPatterns =!= {} && StringContainsQ[desc, pat])),
         "splits" -> Map[<|"account" -> fullName@text@child[#, "account"], "value" -> toQ@text@child[#, "value"]|> &,
           children[child[t, "splits"], "split"]]|>]],
    children[book, "transaction"]];
  <|"file" -> f, "gzip" -> gzipQ[f], "accounts" -> DeleteCases[fullName /@ Keys[accts], ""],
    "guidOf" -> KeyDrop[guidOf, ""], "typeOf" -> Association[fullName[#] -> accts[#]["type"] & /@ Keys[accts]],
    "transactions" -> txns|>];

LFUnder[p_String][a_String] := a === p || StringStartsQ[a, p <> ":"];
LFUnder[ps_List][a_String] := AnyTrue[ps, LFUnder[#][a] &];
sumSplits[txns_, pred_] := Total[Cases[Flatten[Lookup[txns, "splits"]], s_ /; pred[s["account"]] :> s["value"]]];
LFBalanceAt[b_, end_, pred_] := sumSplits[Select[b["transactions"], #date <= end &], pred];
LFActivity[b_, start_, end_, pred_] := sumSplits[Select[b["transactions"], start <= #date <= end && ! #closing &], pred];

(* ============================== figures for one period ============================== *)
(* cfg keys used here:
   entity, number; turnover (account); costOfSales (list); expensesRoot; notAdmin (list, besides cost of sales);
   depreciationExpense; interest (list); tax (list); remuneration; fixedAssets (key -> accounts, in display order);
   depreciationAccounts (key -> account); depreciationRates (key -> rate); cash, debtors (lists); vatDue;
   assetsRoot; liabilitiesRoot; memberLoansRoot; accrualsMatch; alsoCreditors (list); tradeCreditors (list);
   equityRoot; capitalRoot; alsoOtherReserves (list); members (list of <|key, loan, capital, share|>);
   plRoots (roots of income and expense accounts, for the 'nothing unclassified' check). *)

LFFigures[b_, cfg_, start_, end_, months_, prevEnd_] := Module[
  {act, bal, under = LFUnder, cos = cfg["costOfSales"], adminQ, accrualsQ, creditorsQ, otherReservesQ, mappedBS,
   mkeys = Lookup[cfg["members"], "key"], mcfg = Association[#key -> # & /@ cfg["members"]],
   pl, dep, fa, mem, bs, plMapped},
  act[p_] := LFActivity[b, start, end, p];
  bal[p_, d_ : end] := LFBalanceAt[b, d, p];
  adminQ[a_] := under[cfg["expensesRoot"]][a] && ! under[Join[cos, cfg["notAdmin"]]][a];
  accrualsQ[a_] := under[cfg["liabilitiesRoot"]][a] && StringContainsQ[a, cfg["accrualsMatch"]];
  creditorsQ[a_] := (under[cfg["liabilitiesRoot"]][a] && ! under[cfg["memberLoansRoot"]][a] && ! accrualsQ[a]) ||
     under[cfg["alsoCreditors"]][a];
  otherReservesQ[a_] := (under[cfg["equityRoot"]][a] && ! under[cfg["capitalRoot"]][a]) || under[cfg["alsoOtherReserves"]][a];
  mappedBS = Join[Flatten@Values[cfg["fixedAssets"]], cfg["cash"], cfg["debtors"],
    Lookup[cfg["members"], "loan"], Lookup[cfg["members"], "capital"]];
  dep = Association@KeyValueMap[#1 -> -act[under[#2]] &, cfg["depreciationAccounts"]];
  pl = <|"turnover" -> -act[under[cfg["turnover"]]],
    "costOfSales" -> -act[under[cos]],
    "admin" -> -act[adminQ],
    "depreciation" -> -act[under[cfg["depreciationExpense"]]],
    "interest" -> -act[under[cfg["interest"]]]|>;
  pl["grossProfit"] = pl["turnover"] + pl["costOfSales"];
  pl["operatingProfit"] = pl["grossProfit"] + pl["admin"] + pl["depreciation"];
  pl["profitBeforeTax"] = pl["operatingProfit"] + pl["interest"];
  pl["tax"] = -act[under[cfg["tax"]]];
  pl["profitBeforeRemuneration"] = pl["profitBeforeTax"] + pl["tax"];
  pl["remuneration"] = -act[under[cfg["remuneration"]]];
  (* profit available for discretionary division among members *)
  pl["profit"] = pl["profitBeforeRemuneration"] + pl["remuneration"];
  fa = Association@KeyValueMap[#1 -> <|"open" -> bal[under[#2], prevEnd], "close" -> bal[under[#2]],
        "depreciation" -> Lookup[dep, #1, 0]|> &, cfg["fixedAssets"]];
  fa = Map[Append[#, "additions" -> #close - #open + #depreciation] &, fa];
  mem = Association@Map[Function[m,
      m -> <|"loanOpen" -> -bal[under@mcfg[m]["loan"], prevEnd], "loanClose" -> -bal[under@mcfg[m]["loan"]],
        "capitalOpen" -> -bal[under@mcfg[m]["capital"], prevEnd], "capitalClose" -> -bal[under@mcfg[m]["capital"]]|>],
     mkeys];
  mem = Map[Join[#, <|"open" -> #loanOpen + #capitalOpen, "close" -> #loanClose + #capitalClose,
        "loanMovement" -> #loanClose - #loanOpen|>] &, mem];
  (* the result is divided by the profit-sharing ratio; any other movement on capital is a withdrawal *)
  mem = Association@KeyValueMap[#1 -> Join[#2, <|"profitShare" -> mcfg[#1]["share"] pl["profit"],
        "withdrawals" -> #2["capitalClose"] - #2["capitalOpen"] - mcfg[#1]["share"] pl["profit"]|>] &, mem];
  bs = <|"fixed" -> Total[Lookup[Values[fa], "close"]],
    "cash" -> bal[under[cfg["cash"]]], "debtors" -> bal[under[cfg["debtors"]]], "vatDue" -> bal[under[cfg["vatDue"]]],
    (* any other asset account left with a balance (the 'no unmapped balances' test also reports it) *)
    "otherAssets" -> bal[under[cfg["assetsRoot"]][#] && ! under[mappedBS][#] &],
    "creditors" -> -bal[creditorsQ], "tradeCreditors" -> -bal[under[cfg["tradeCreditors"]]],
    "accruals" -> -bal[accrualsQ],
    "loans" -> Total[Max[0, #] & /@ Lookup[Values[mem], "loanClose"]], "capital" -> Total[Lookup[Values[mem], "capitalClose"]],
    "otherReserves" -> -bal[otherReservesQ], "otherReservesOpen" -> -bal[otherReservesQ, prevEnd],
    (* member loan accounts in debit, i.e. amounts members owe the LLP *)
    "dueFromMembers" -> Total[Max[0, -#] & /@ Lookup[Values[mem], "loanClose"]]|>;
  bs["otherCreditors"] = bs["creditors"] - bs["tradeCreditors"];
  bs["otherDebtors"] = bs["debtors"] - bs["vatDue"];
  bs["debtorsTotal"] = bs["debtors"] + bs["dueFromMembers"];
  bs["currentAssets"] = bs["cash"] + bs["debtorsTotal"] + bs["otherAssets"];
  bs["currentLiabilities"] = bs["creditors"] + bs["accruals"];
  bs["netCurrentAssets"] = bs["currentAssets"] - bs["currentLiabilities"];
  bs["netAssets"] = bs["fixed"] + bs["netCurrentAssets"];
  bs["membersOtherInterests"] = bs["capital"] + bs["otherReserves"];
  bs["membersInterests"] = bs["loans"] + bs["membersOtherInterests"];
  plMapped = Join[{cfg["turnover"]}, cfg["interest"], {cfg["depreciationExpense"]}, cfg["tax"], {cfg["remuneration"]}];
  <|"entity" -> cfg["entity"], "number" -> cfg["number"],
    "periodStart" -> LFIsoDate[start], "periodEnd" -> LFIsoDate[end], "months" -> months,
    "pl" -> pl, "depreciationByAsset" -> dep, "fixedAssets" -> fa, "balanceSheet" -> bs, "members" -> mem,
    "unclassified" -> <|
      "plActivity" -> act[(under[cfg["plRoots"]][#] && ! under[plMapped][#] && ! under[cos][#] && ! adminQ[#]) &],
      "bsBalance" -> Select[AssociationMap[bal[Function[a, a === #]] &,
          Select[b["accounts"], ! under[cfg["plRoots"]][#] && ! under[mappedBS][#] && ! creditorsQ[#] && ! accrualsQ[#] &]],
        # != 0 &]|>|>];

money[x_] := N[Round[x, 1/100]];
toJSON[x_Association] := Map[toJSON, x];
toJSON[x_List] := toJSON /@ x;
toJSON[x_Integer] := x;
toJSON[x_?NumericQ] := money[x];
toJSON[x_] := x;
(* money as plain decimals with two places (RawJSON would write 3.3e3) *)
LFWriteJSON[file_, data_] := Export[file,
   StringReplace[ExportString[toJSON@KeyDrop[data, "unclassified"], "RawJSON", "Compact" -> False],
    RegularExpression["-?\\d+(\\.\\d+)?e-?\\d+|-?\\d+\\.\\d+"] :> ToString@NumberForm[ToExpression@StringReplace["$0", "e" -> "*^"], {Infinity, 2}]],
   "Text", CharacterEncoding -> "UTF8"];

(* ============================== display: whole pounds that cast ============================== *)

pounds[x_] := Floor[Abs[x] + 1/2] Sign[x];
pr[x_] := pounds[Rationalize[x, 0]];
LFFormat[x_] := With[{r = pr[x]},
   Which[r == 0, "-", r < 0, "(" <> ToString@NumberForm[-r, DigitBlock -> 3] <> ")", True, ToString@NumberForm[r, DigitBlock -> 3]]];

(* round a list so it sums to target: start from each rounded value, then move the items with the
   largest rounding error one pound at a time; ties go to the earlier item *)
forceRound[xs_List, target_Integer] := Module[{r = pr /@ xs, e, d, i},
   e = Rationalize[xs, 0] - r;
   d = target - Total[r];
   Do[i = First@Ordering[-Sign[d] e, 1]; r[[i]] += Sign[d]; e[[i]] -= Sign[d], {Abs[d]}];
   r];
bsDisp[bs_, fa_] := Module[{d = <||>},
   d["faClose"] = pr[#["close"]] & /@ fa;
   d["fixed"] = Total[d["faClose"]];
   Scan[(d[#] = pr[bs[#]]) &, {"cash", "vatDue", "otherDebtors", "dueFromMembers", "otherAssets", "tradeCreditors",
      "otherCreditors", "accruals", "capital", "otherReserves", "loans"}];
   d["debtorsTotal"] = d["dueFromMembers"] + d["vatDue"] + d["otherDebtors"];
   d["currentAssets"] = d["cash"] + d["debtorsTotal"] + d["otherAssets"];
   d["creditors"] = d["tradeCreditors"] + d["otherCreditors"];
   d["currentLiabilities"] = d["creditors"] + d["accruals"];
   d["netCurrentAssets"] = d["currentAssets"] - d["currentLiabilities"];
   d["netAssets"] = d["fixed"] + d["netCurrentAssets"];
   d["membersOtherInterests"] = d["capital"] + d["otherReserves"];
   d["membersInterests"] = d["membersOtherInterests"] + d["loans"];
   d];
plDisp[pl_] := Module[{d = <||>},
   Scan[(d[#] = pr[pl[#]]) &, {"turnover", "costOfSales", "admin", "depreciation", "interest", "tax", "remuneration"}];
   d["grossProfit"] = d["turnover"] + d["costOfSales"];
   d["operatingProfit"] = d["grossProfit"] + d["admin"] + d["depreciation"];
   d["profitBeforeTax"] = d["operatingProfit"] + d["interest"];
   d["profitBeforeRemuneration"] = d["profitBeforeTax"] + d["tax"];
   d["profit"] = d["profitBeforeRemuneration"] + d["remuneration"];
   d];

(* Display figures (integers, whole pounds), keyed by template slot name. cur and prev are the figures
   (as read back from JSON). Where a figure is shown in two places, the movement line absorbs the
   rounding: fixed-asset depreciation = closing - opening - additions; members' withdrawals and loan
   movements likewise; member columns are forced to the totals by largest remainder.
   "PriorPL" -> "AsFiled" (default) rounds each prior-period P&L line on its own, as filed accounts
   usually show it (so it may not cast); "Cast" makes it cast. *)
Options[LFCastDisplay] = {"PriorPL" -> "AsFiled"};
LFCastDisplay[cur_, prev_, OptionsPattern[]] := Module[{B, Bp, P, Pp, assets, mems, disp = <||>},
  B = bsDisp[cur["balanceSheet"], cur["fixedAssets"]]; Bp = bsDisp[prev["balanceSheet"], prev["fixedAssets"]];
  P = plDisp[cur["pl"]];
  Pp = If[OptionValue["PriorPL"] === "Cast", plDisp[prev["pl"]], pr /@ prev["pl"]];
  assets = Keys[cur["fixedAssets"]]; mems = Keys[cur["members"]];
  KeyValueMap[(disp["bs_" <> #1] = #2) &, KeyDrop[B, "faClose"]]; KeyValueMap[(disp["bsp_" <> #1] = #2) &, KeyDrop[Bp, "faClose"]];
  KeyValueMap[(disp["pl_" <> #1] = #2) &, P]; KeyValueMap[(disp["plp_" <> #1] = #2) &, Pp];
  Scan[Function[k,
     disp["fa_" <> k <> "_open"] = Bp["faClose"][k]; disp["fap_" <> k <> "_close"] = Bp["faClose"][k];
     disp["fa_" <> k <> "_close"] = B["faClose"][k];
     disp["fa_" <> k <> "_add"] = pr[cur["fixedAssets"][k]["additions"]];
     disp["fa_" <> k <> "_dep"] = disp["fa_" <> k <> "_close"] - disp["fa_" <> k <> "_open"] - disp["fa_" <> k <> "_add"]], assets];
  disp["fa_total_open"] = Total[disp["fa_" <> # <> "_open"] & /@ assets];
  disp["fa_total_additions"] = Total[disp["fa_" <> # <> "_add"] & /@ assets];
  disp["fa_total_depreciation"] = Total[disp["fa_" <> # <> "_dep"] & /@ assets];
  disp["fa_total_close"] = Total[disp["fa_" <> # <> "_close"] & /@ assets];
  disp["dep_charge"] = -P["depreciation"]; disp["depp_charge"] = -Pp["depreciation"];
  (* members' other interests: the capital column runs between the balance-sheet lines, with the
     result as the profit line; withdrawals balance it *)
  disp["m_total_capitalOpen"] = Bp["capital"]; disp["m_total_capitalClose"] = B["capital"];
  disp["m_total_profitShare"] = P["profit"];
  disp["m_total_withdrawals"] = disp["m_total_capitalClose"] - disp["m_total_capitalOpen"] - disp["m_total_profitShare"];
  disp["oi_res_open"] = Bp["otherReserves"]; disp["oi_res_close"] = B["otherReserves"]; disp["oi_res_move"] = B["otherReserves"] - Bp["otherReserves"];
  disp["oi_total_open"] = disp["m_total_capitalOpen"] + disp["oi_res_open"];
  disp["oi_total_share"] = disp["m_total_profitShare"] + disp["oi_res_move"];
  disp["oi_total_withdrawals"] = disp["m_total_withdrawals"];
  disp["oi_total_close"] = disp["m_total_capitalClose"] + disp["oi_res_close"];
  (* total members' interests by member *)
  disp["m_total_open"] = Bp["membersInterests"]; disp["m_total_close"] = B["membersInterests"];
  disp["m_total_loanMovement"] = disp["m_total_close"] - disp["m_total_open"] - disp["m_total_profitShare"] - disp["m_total_withdrawals"];
  With[{col = Function[{field, target}, AssociationThread[mems, forceRound[cur["members"][#][field] & /@ mems, target]]]},
   Module[{o = col["open", disp["m_total_open"]], c = col["close", disp["m_total_close"]],
      sh = col["profitShare", disp["m_total_profitShare"]], w = col["withdrawals", disp["m_total_withdrawals"]]},
    Scan[Function[m, disp["m_" <> m <> "_open"] = o[m]; disp["m_" <> m <> "_close"] = c[m]; disp["m_" <> m <> "_share"] = sh[m];
       disp["m_" <> m <> "_withdrawals"] = w[m]; disp["m_" <> m <> "_loan"] = c[m] - o[m] - sh[m] - w[m]], mems]]];
  disp];

(* each figure rounded on its own, formatted: kept only to report where casting changed a printed figure *)
LFPlainSlots[cur_, prev_] := Association@Flatten@{
   KeyValueMap[{"pl_" <> #1 -> LFFormat[#2], "plp_" <> #1 -> LFFormat[prev["pl"][#1]]} &, cur["pl"]],
   KeyValueMap[{"bs_" <> #1 -> LFFormat[#2], "bsp_" <> #1 -> LFFormat[prev["balanceSheet"][#1]]} &, cur["balanceSheet"]],
   KeyValueMap[Function[{k, v}, {"fa_" <> k <> "_open" -> LFFormat[v["open"]], "fa_" <> k <> "_add" -> LFFormat[v["additions"]],
       "fa_" <> k <> "_dep" -> LFFormat[-v["depreciation"]], "fa_" <> k <> "_close" -> LFFormat[v["close"]],
       "fap_" <> k <> "_close" -> LFFormat[prev["fixedAssets"][k]["close"]]}], cur["fixedAssets"]],
   Function[part, "fa_total_" <> part -> LFFormat[Total[#[part] & /@ Values[cur["fixedAssets"]]] (If[part === "depreciation", -1, 1])]] /@
     {"open", "additions", "depreciation", "close"},
   KeyValueMap[Function[{m, v}, {"m_" <> m <> "_open" -> LFFormat[v["open"]], "m_" <> m <> "_share" -> LFFormat[v["profitShare"]],
       "m_" <> m <> "_withdrawals" -> LFFormat[v["withdrawals"]],
       "m_" <> m <> "_loan" -> LFFormat[v["loanMovement"]], "m_" <> m <> "_close" -> LFFormat[v["close"]]}], cur["members"]],
   Function[part, "m_total_" <> part -> LFFormat[Total[#[part] & /@ Values[cur["members"]]]]] /@
     {"open", "profitShare", "withdrawals", "loanMovement", "close", "capitalOpen", "capitalClose"},
   "dep_charge" -> LFFormat[-cur["pl"]["depreciation"]], "depp_charge" -> LFFormat[-prev["pl"]["depreciation"]]};

(* ============================== tests ============================== *)

(* checks that hold for any book: the balance sheet balances, nothing is left unclassified, debtors
   other than VAT (no row in the printed note) are nil, the result is fully allocated, depreciation is
   rate x months/12 on opening NBV, and this period opens where the prior one closed *)
LFStructuralTests[cur_, prev_, cfg_] := Flatten@{
   Table[{
     VerificationTest[f["balanceSheet"]["netAssets"] == f["balanceSheet"]["membersInterests"], True, TestID -> f["periodEnd"] <> " members' interests = net assets"],
     VerificationTest[f["unclassified"]["plActivity"], 0, TestID -> f["periodEnd"] <> " all P&L activity classified"],
     VerificationTest[f["unclassified"]["bsBalance"], <||>, TestID -> f["periodEnd"] <> " no unmapped balances"],
     VerificationTest[f["balanceSheet"]["otherDebtors"], 0, TestID -> f["periodEnd"] <> " debtors are VAT only"]}, {f, {prev, cur}}],
   VerificationTest[Total[Lookup[Values[cur["members"]], "profitShare"]] == cur["pl"]["profit"], True, TestID -> cur["periodEnd"] <> " result fully allocated"],
   VerificationTest[AllTrue[Keys[cfg["depreciationAccounts"]],
      Round[cfg["depreciationRates"][#] cur["months"]/12 cur["fixedAssets"][#]["open"], 1/100] == cur["depreciationByAsset"][#] &],
     True, TestID -> cur["periodEnd"] <> " depreciation = rate x months/12 x opening NBV"],
   VerificationTest[money /@ Lookup[Values[cur["fixedAssets"]], "open"], money /@ Lookup[Values[prev["fixedAssets"]], "close"],
     TestID -> cur["periodEnd"] <> " opening fixed assets = prior closing"]};

(* expected: <|periodEnd -> <|"tolerance" -> t or <|section -> t|> (optional, default exact), "pl" -> <|...|>, "balanceSheet" -> <|...|>,
   "depreciationByAsset" -> <|...|>, "fixedAssetsClose" -> <|...|>, "members" -> <|key -> <|field -> v|>|>|>,
   "printed" -> <|slot -> whole pounds|>|>. Money in pounds and pence. Every value given is checked. *)
LFExpectedTests[cur_, prev_, disp_, expected_] := Module[{byEnd = <|cur["periodEnd"] -> cur, prev["periodEnd"] -> prev|>, one},
  one[f_, e_] := Module[{t = Lookup[e, "tolerance", 0], tol, chk, id = f["periodEnd"] <> " "},
    (* a tolerance in pounds: one number for every section, or by section (missing sections exact) *)
    tol[sec_] := If[AssociationQ[t], Lookup[t, sec, 0], t];
    chk[sec_, name_, got_Association, want_Association] := VerificationTest[
      SubsetQ[Keys[got], Keys[want]] && Max[0, Abs@Values[money /@ KeyTake[got, Keys[want]] - want]] <= tol[sec], True,
      TestID -> id <> name];
    Flatten@{
      If[KeyExistsQ[e, "pl"], chk["pl", "income statement", f["pl"], e["pl"]], {}],
      If[KeyExistsQ[e, "balanceSheet"], chk["balanceSheet", "balance sheet", f["balanceSheet"], e["balanceSheet"]], {}],
      If[KeyExistsQ[e, "depreciationByAsset"], chk["depreciationByAsset", "depreciation by asset", f["depreciationByAsset"], e["depreciationByAsset"]], {}],
      If[KeyExistsQ[e, "fixedAssetsClose"], chk["fixedAssetsClose", "fixed assets", #["close"] & /@ f["fixedAssets"], e["fixedAssetsClose"]], {}],
      If[KeyExistsQ[e, "members"], KeyValueMap[chk["members", "members: " <> #1, f["members"][#1], #2] &, e["members"]], {}]}];
  Flatten@{
    KeyValueMap[If[KeyExistsQ[byEnd, #1], one[byEnd[#1], #2], VerificationTest[False, True, TestID -> "no figures for " <> #1]] &,
     KeyDrop[expected, "printed"]],
    If[KeyExistsQ[expected, "printed"],
     VerificationTest[KeyTake[disp, Keys[expected["printed"]]], expected["printed"], TestID -> "printed figures"], {}]}];

LFCastTests[disp_, assets_, mems_] := Module[{sumQ, fa = "fa_" <> # <> "_" &},
  sumQ[total_, parts_List] := disp[total] == Total[disp /@ parts];
  Flatten@{
    Table[With[{x = pre <> "_"}, {
       VerificationTest[sumQ[x <> "fixed", (If[pre === "bs", "fa_", "fap_"] <> # <> "_close") & /@ assets], True, TestID -> x <> "fixed casts"],
       VerificationTest[sumQ[x <> "debtorsTotal", x <> # & /@ {"dueFromMembers", "vatDue", "otherDebtors"}], True, TestID -> x <> "debtors cast"],
       VerificationTest[sumQ[x <> "currentAssets", x <> # & /@ {"cash", "debtorsTotal", "otherAssets"}], True, TestID -> x <> "current assets cast"],
       VerificationTest[sumQ[x <> "creditors", x <> # & /@ {"tradeCreditors", "otherCreditors"}], True, TestID -> x <> "creditors cast"],
       VerificationTest[sumQ[x <> "currentLiabilities", x <> # & /@ {"creditors", "accruals"}], True, TestID -> x <> "current liabilities cast"],
       VerificationTest[disp[x <> "netAssets"] == disp[x <> "fixed"] + disp[x <> "currentAssets"] - disp[x <> "currentLiabilities"], True, TestID -> x <> "net assets cast"],
       VerificationTest[sumQ[x <> "membersOtherInterests", x <> # & /@ {"capital", "otherReserves"}], True, TestID -> x <> "members' other interests cast"],
       VerificationTest[sumQ[x <> "membersInterests", x <> # & /@ {"membersOtherInterests", "loans"}], True, TestID -> x <> "members' interests cast"],
       VerificationTest[disp[x <> "netAssets"] == disp[x <> "membersInterests"], True, TestID -> x <> "net assets = members' interests as printed"]}],
     {pre, {"bs", "bsp"}}],
    With[{x = "pl_"}, {
      VerificationTest[sumQ[x <> "grossProfit", x <> # & /@ {"turnover", "costOfSales"}], True, TestID -> x <> "gross profit casts"],
      VerificationTest[sumQ[x <> "operatingProfit", x <> # & /@ {"grossProfit", "admin", "depreciation"}], True, TestID -> x <> "operating profit casts"],
      VerificationTest[sumQ[x <> "profitBeforeTax", x <> # & /@ {"operatingProfit", "interest"}], True, TestID -> x <> "profit before tax casts"],
      VerificationTest[sumQ[x <> "profit", x <> # & /@ {"profitBeforeTax", "tax", "remuneration"}], True, TestID -> x <> "profit for division casts"]}],
    (* fixed assets note: each column, each row, and the ties to the balance sheet and the P&L *)
    VerificationTest[AllTrue[Append[assets, "total"], disp[fa[#] <> "open"] + disp[fa[#] <> If[# === "total", "additions", "add"]] +
         disp[fa[#] <> If[# === "total", "depreciation", "dep"]] == disp[fa[#] <> "close"] &], True, TestID -> "fixed assets note: columns cast"],
    VerificationTest[AllTrue[{{"open", "open"}, {"add", "additions"}, {"dep", "depreciation"}, {"close", "close"}},
       Function[p2, disp["fa_total_" <> p2[[2]]] == Total[Function[k, disp[fa[k] <> p2[[1]]]] /@ assets]]], True, TestID -> "fixed assets note: rows cast"],
    VerificationTest[{disp["fa_total_close"], disp["fa_total_open"], disp["fa_total_depreciation"], disp["dep_charge"]},
      {disp["bs_fixed"], disp["bsp_fixed"], disp["pl_depreciation"], -disp["pl_depreciation"]}, TestID -> "fixed assets note ties to balance sheet and P&L"],
    (* members' interests notes *)
    VerificationTest[{disp["m_total_capitalOpen"] + disp["m_total_profitShare"] + disp["m_total_withdrawals"], disp["oi_res_open"] + disp["oi_res_move"],
       disp["oi_total_open"] + disp["oi_total_share"] + disp["oi_total_withdrawals"]}, {disp["m_total_capitalClose"], disp["oi_res_close"], disp["oi_total_close"]},
      TestID -> "members' other interests: columns cast"],
    VerificationTest[{disp["oi_total_close"], disp["oi_total_open"], disp["m_total_profitShare"]},
      {disp["bs_membersOtherInterests"], disp["bsp_membersOtherInterests"], disp["pl_profit"]}, TestID -> "members' other interests tie to balance sheet and P&L"],
    VerificationTest[AllTrue[Append[mems, "total"], disp["m_" <> # <> "_open"] + disp["m_" <> # <> "_withdrawals"] +
         disp["m_" <> # <> If[# === "total", "_profitShare", "_share"]] + disp["m_" <> # <> If[# === "total", "_loanMovement", "_loan"]] ==
         disp["m_" <> # <> "_close"] &], True, TestID -> "members' interests by member: columns cast"],
    VerificationTest[AllTrue[{{"open", "open"}, {"withdrawals", "withdrawals"}, {"share", "profitShare"}, {"loan", "loanMovement"}, {"close", "close"}},
       Function[p2, disp["m_total_" <> p2[[2]]] == Total[Function[m, disp["m_" <> m <> "_" <> p2[[1]]]] /@ mems]]], True, TestID -> "members' interests by member: rows cast"],
    VerificationTest[{disp["m_total_close"], disp["m_total_open"]}, {disp["bs_membersInterests"], disp["bsp_membersInterests"]},
      TestID -> "members' interests by member tie to balance sheet"]}];

LFRunTests[tests_List, label_String] := Module[{report = TestReport[tests]},
  Scan[Print[If[#["Outcome"] === "Success", "PASS  ", "FAIL  "], #["TestID"],
      If[#["Outcome"] === "Success", "", "   got " <> ToString[#["ActualOutput"], InputForm] <> "  expected " <> ToString[#["ExpectedOutput"], InputForm]]] &,
    Values@report["TestResults"]];
  Print[report["TestsSucceededCount"], " ", label, " passed, ", report["TestsFailedCount"], " failed"];
  report["TestsFailedCount"]];

(* ============================== output ============================== *)

LFBuildHash[files_List] := Hash[Join @@ (ReadByteArray /@ files), "SHA256", "HexString"];

(* fills the template (slots in backticks) and prints it; only data: URLs are allowed, so nothing is
   fetched. Returns 0, or 4 (unfilled slots) or 3 (WeasyPrint failed). *)
LFRender[weasy_String, template_String, slots_Association, htmlFile_String, pdfFile_String] := Module[{html, r},
  html = TemplateApply[FileTemplate[template], slots];
  If[StringContainsQ[html, "`"], Print["Unfilled template slots: ", StringCases[html, "`" ~~ Shortest[x__] ~~ "`" :> x]]; Return[4]];
  Export[htmlFile, html, "Text", CharacterEncoding -> "UTF8"];
  r = RunProcess[{weasy, "--allowed-protocols", "data", htmlFile, pdfFile}];
  If[r["ExitCode"] =!= 0, Print[r["StandardError"]]; Return[3]];
  0];

(* 0 if the PDF has `pages` pages and its text (pdftotext -layout) contains every string; else 10 *)
LFCheckPDF[pdf_String, pages_Integer, mustShow_List] := Module[{poppler, n, txt, missing},
  poppler = SelectFirst[{"/opt/homebrew/bin", "/opt/local/bin", "/usr/local/bin", "/usr/bin"}, FileExistsQ[FileNameJoin[{#, "pdftotext"}]] &, None];
  If[poppler === None, Print["pdftotext (poppler) not found: cannot check the PDF. Do not file it unchecked."]; Return[10]];
  n = FromDigits@First@StringCases[RunProcess[{FileNameJoin[{poppler, "pdfinfo"}], pdf}]["StandardOutput"],
      "Pages:" ~~ Whitespace ~~ k : DigitCharacter .. :> k, 1];
  txt = RunProcess[{FileNameJoin[{poppler, "pdftotext"}], "-layout", pdf, "-"}]["StandardOutput"];
  missing = Select[mustShow, ! StringContainsQ[txt, #] &];
  If[n =!= pages || missing =!= {},
   Print["PDF CHECK FAILED: ", n, " pages (expected ", pages, ")",
    If[missing === {}, "", "; not found in its text: " <> StringRiffle[missing, ", "]]];
   Print["Do not file ", pdf, ". It is left in place for inspection."]; Return[10]];
  Print["PDF check: ", n, " pages; all ", Length[mustShow], " required strings found"];
  0];

(* ============================== year-end close ============================== *)
(* cfg keys: assets (list of <|label, word, rate, cost, dep, nbv (list)|>, in posting order); depreciationExpense;
   transferOrder (labels); vatWriteOffPence (integer, 0 = none); vatInput; vatExpense;
   closeMembers (list of <|name, share, loan, capital|>); balanceLoans (True/False); closeTo; closingDescription
   (with <start>, <end>, <months>, <endLong>). Steps, all dated the period end:
   1 depreciation, 2 transfers to cost, 3 VAT write-off, 4 balancing of members' loans,
   5 closing of INCOME and EXPENSE accounts (book_closing slot), 6 allocation to members' capital.
   Returns 0 done, 7 output exists, 8 already closed for this date, 9 a check failed. *)

Options[LFYearEndClose] = {"DryRun" -> False, "Output" -> Automatic};
LFYearEndClose[inBook_String, start_String, end_String, cfg_, OptionsPattern[]] := Catch@Module[
  {fail, b, raw, guidOf, typeOf, txns, startD, endD, months, prevEnd, startI, endI, prevEndI, outFile, under = LFUnder,
   assets = cfg["assets"], members = cfg["closeMembers"], closeTo = cfg["closeTo"], proposed = {}, balance, halfUp, divide,
   post, moneyP, longDate, fullDate, monthsText, closeToBefore, nbv, dep, sharing, plAccts, balOf, desc5, closingTotal = 0,
   leftover, already, stepPattern, esc, guid, frac, entered, splitXML, txXML, lastPos, newRaw, countRe, tmp, bytes, dry = OptionValue["DryRun"]},
  fail[msg__] := (Print["Check failed: ", msg]; Throw[9]);
  startD = DateObject[start, "Day"]; endD = DateObject[end, "Day"];
  months = Round@QuantityMagnitude@DateDifference[startD, DatePlus[endD, 1], "Month"];
  prevEnd = DateString[DatePlus[startD, -1], {"Year", "-", "Month", "-", "Day"}];
  outFile = Replace[OptionValue["Output"], Automatic :>
     FileNameJoin[{DirectoryName[inBook], FileBaseName[inBook] <> "_closed_" <> end <> "." <> FileExtension[inBook]}]];
  If[! dry && FileExistsQ[outFile], Print["Not overwriting: ", outFile]; Throw[7]];
  If[Total[Lookup[members, "share"]] != 1, fail["profit shares add to ", Total[Lookup[members, "share"]]]];
  b = LFLoadBook[inBook];
  raw = FromCharacterCode[ToCharacterCode[If[b["gzip"], Import[inBook, {"GZIP", "String"}], Import[inBook, "String"]]], "UTF8"];
  guidOf = b["guidOf"]; typeOf = b["typeOf"];
  txns = Map[<|"date" -> #date, "description" -> #description, "keys" -> #keys,
      "splits" -> (<|"account" -> #account, "pence" -> 100 #value|> & /@ #splits)|> &, b["transactions"]];
  startI = FromDigits@StringDelete[start, "-"]; endI = FromDigits@StringDelete[end, "-"]; prevEndI = FromDigits@StringDelete[prevEnd, "-"];
  Print["Read ", inBook, ": ", Length[guidOf] + 1, " accounts, ", Length[txns], " transactions", If[b["gzip"], " (gzip)", ""]];
  Scan[If[! KeyExistsQ[guidOf, #], fail["no account ", #]] &,
   Flatten@{Lookup[assets, "cost"], Lookup[assets, "dep"], cfg["depreciationExpense"], cfg["vatInput"], cfg["vatExpense"], closeTo,
     Lookup[members, "loan"], Lookup[members, "capital"]}];
  (* refuse a book that already has year-end transactions on this date *)
  stepPattern = "Depreciation " | "Transfer depreciation" | "Unclaimed VAT" | "Balancing loan" | "Closing book" | "Allocation of capital";
  already = Select[txns, #date === endI && (MemberQ[#keys, "book_closing"] || StringStartsQ[#description, stepPattern]) &];
  If[already =!= {}, Print["The book already has year-end transactions dated ", end, ":"];
   Scan[Print["  ", #description] &, already]; Print["Nothing done: run this on the book before the close."]; Throw[8]];
  balance[pred_, date_] := Total[Cases[Flatten[Lookup[Select[Join[txns, proposed], #date <= date &], "splits"]],
      s_ /; pred[s["account"]] :> s["pence"]]];
  halfUp[x_] := Sign[x] Floor[Abs[x] + 1/2];
  (* split total pence by weights, rounding each toward zero; odd pence go to the last entries *)
  divide[total_Integer, ws_List] := Module[{r = Sign[total] Floor[Abs[total] ws/Total[ws]], d, n = Length[ws]},
    d = total - Total[r];
    Do[r[[n - Mod[k, n]]] += Sign[d], {k, 0, Abs[d] - 1}]; r];
  post[desc_, splits_, keys_ : {}] := AppendTo[proposed,
    <|"date" -> endI, "description" -> desc, "keys" -> keys,
      "splits" -> (<|"account" -> #[[1]], "pence" -> #[[2]], "memo" -> If[Length[#] > 2, #[[3]], None]|> & /@ splits)|>];
  moneyP[p_] := ToString@NumberForm[p/100., {Infinity, 2}, DigitBlock -> Infinity];
  longDate[d_] := DateString[d, {"DayShort", " ", "MonthNameShort", " ", "Year"}];
  fullDate[d_] := DateString[d, {"DayShort", " ", "MonthName", " ", "Year"}];
  monthsText = ToString[months] <> "/12";
  closeToBefore = Total[Cases[Flatten[Lookup[Select[txns, #date <= endI &], "splits"]], s_ /; s["account"] === closeTo :> s["pence"]]];
  (* 1. depreciation on opening NBV *)
  nbv = Association[#label -> balance[under[#nbv], prevEndI] & /@ assets];
  dep = Association[#label -> halfUp[#rate months/12 nbv[#label]] & /@ assets];
  If[Total[dep] != 0,
   post["Depreciation " <> ToString[months] <> " months " <> longDate[startD] <> " - " <> longDate[endD],
    Prepend[
     Function[a, {a["dep"], -dep[a["label"]], a["label"] <> " " <> ToString[Round[100 a["rate"]]] <> "% reducing balance x " <>
         monthsText <> " on " <> moneyP[nbv[a["label"]]]}] /@ Select[assets, dep[#label] != 0 &],
     {cfg["depreciationExpense"], Total[dep], ToString[months] <> " months: " <>
       StringRiffle[(#label <> " " <> moneyP[dep[#label]]) & /@ Select[assets, dep[#label] != 0 &], ", "]}]]];
  (* 2. transfer each asset's depreciation for the period to its cost account *)
  Scan[Function[lab, With[{a = SelectFirst[assets, #label === lab &]},
      With[{p = -Total[Cases[Flatten[Lookup[Select[Join[txns, proposed], startI <= #date <= endI &], "splits"]],
            s_ /; s["account"] === a["dep"] && s["pence"] < 0 :> s["pence"]]]},
       If[p != 0, post["Transfer depreciation to capital a/c for " <> a["word"], {{a["dep"], p}, {a["cost"], -p}}]]]]],
   cfg["transferOrder"]];
  (* 3. unclaimed input VAT *)
  If[cfg["vatWriteOffPence"] != 0,
   With[{v = balance[under[cfg["vatInput"]], endI]},
    If[cfg["vatWriteOffPence"] > v, fail["VAT write-off ", moneyP[cfg["vatWriteOffPence"]], " exceeds the ", cfg["vatInput"], " balance ", moneyP[v]]]];
   post["Unclaimed VAT to be written off", {{cfg["vatExpense"], cfg["vatWriteOffPence"]}, {cfg["vatInput"], -cfg["vatWriteOffPence"]}}]];
  (* 4. members' loans in proportion to shares *)
  sharing = Select[members, #share > 0 &];
  If[TrueQ[cfg["balanceLoans"]] && Length[sharing] > 1,
   With[{bal = balance[under[#loan], endI] & /@ sharing},
    With[{target = divide[Total[bal], Lookup[sharing, "share"]]},
     If[bal =!= target, post["Balancing loan transfer", Transpose[{Lookup[sharing, "loan"], target - bal}]]]]]];
  (* 5. close income and expense accounts to capital, as GnuCash's Close Book: one transaction each *)
  plAccts[type_] := Select[Keys[guidOf], typeOf[#] === type &];
  balOf[acc_] := Total[Cases[Flatten[Lookup[Select[Join[txns, proposed], #date <= endI &], "splits"]], s_ /; s["account"] === acc :> s["pence"]]];
  desc5 = StringReplace[cfg["closingDescription"], {"<start>" -> StringTake[start, 4], "<end>" -> StringTake[end, 4],
     "<months>" -> ToString[months], "<endLong>" -> fullDate[endD]}];
  Scan[Function[type, With[{bs = Select[{#, balOf[#]} & /@ plAccts[type], #[[2]] != 0 &]},
      If[bs =!= {}, closingTotal += Total[bs[[All, 2]]];
       post[desc5, Join[{{closeTo, Total[bs[[All, 2]]]}}, {#[[1]], -#[[2]]} & /@ bs], {"book_closing"}]]]],
   {"INCOME", "EXPENSE"}];
  (* 6. allocate the result (a debit total is a loss) to members' capital by share *)
  If[closingTotal != 0,
   post["Allocation of capital", Append[Transpose[{Lookup[sharing, "capital"], divide[closingTotal, Lookup[sharing, "share"]]}],
      {closeTo, -closingTotal}]]];
  (* checks *)
  Scan[If[Total[#splits[[All, "pence"]]] != 0, fail["unbalanced: ", #description]] &, proposed];
  leftover = Select[Join[plAccts["INCOME"], plAccts["EXPENSE"]], balOf[#] != 0 &];
  If[leftover =!= {}, fail["income or expense balances left after closing: ", leftover]];
  If[balOf[closeTo] != closeToBefore, fail[closeTo, " own balance changed by the close"]];
  Print["Period ", start, " to ", end, ": ", months, " months. Proposed transactions, dated ", end, ":"];
  Scan[Function[t, Print["\n", t["description"], If[t["keys"] =!= {}, "   [" <> StringRiffle[t["keys"], ", "] <> "]", ""]];
     Scan[Print["    ", StringPadRight[#account, 52], StringPadLeft[moneyP[#pence], 12],
         If[StringQ[#memo], "   " <> #memo, ""]] &, t["splits"]]], proposed];
  Print["\nResult for the period: ", If[closingTotal > 0, "loss ", "profit "], moneyP[Abs[closingTotal]]];
  If[dry, Print["Dry run: nothing written."]; Throw[0]];
  (* write the new book: transactions inserted after the last one, count updated, same compression *)
  esc[s_String] := StringReplace[s, {"&" -> "&amp;", "<" -> "&lt;", ">" -> "&gt;"}];
  guid[] := ToLowerCase@StringDelete[CreateUUID[], "-"];
  frac[p_Integer] := ToString[p] <> "/100";
  entered = DateString[TimeZoneConvert[Now, 0], {"Year", "-", "Month", "-", "Day", " ", "Hour", ":", "Minute", ":", "Second"}] <> " +0000";
  splitXML[s_] := StringJoin["    <trn:split>\n      <split:id type=\"guid\">", guid[], "</split:id>\n",
    If[StringQ[s["memo"]], "      <split:memo>" <> esc[s["memo"]] <> "</split:memo>\n", ""],
    "      <split:reconciled-state>n</split:reconciled-state>\n      <split:value>", frac[s["pence"]],
    "</split:value>\n      <split:quantity>", frac[s["pence"]], "</split:quantity>\n      <split:account type=\"guid\">",
    guidOf[s["account"]], "</split:account>\n    </trn:split>\n"];
  txXML[t_] := StringJoin["<gnc:transaction version=\"2.0.0\">\n  <trn:id type=\"guid\">", guid[], "</trn:id>\n",
    "  <trn:currency>\n    <cmdty:space>CURRENCY</cmdty:space>\n    <cmdty:id>GBP</cmdty:id>\n  </trn:currency>\n",
    "  <trn:date-posted>\n    <ts:date>", end, " 10:59:00 +0000</ts:date>\n  </trn:date-posted>\n",
    "  <trn:date-entered>\n    <ts:date>", entered, "</ts:date>\n  </trn:date-entered>\n",
    "  <trn:description>", esc[t["description"]], "</trn:description>\n  <trn:slots>\n",
    If[MemberQ[t["keys"], "book_closing"], "    <slot>\n      <slot:key>book_closing</slot:key>\n      <slot:value type=\"integer\">1</slot:value>\n    </slot>\n", ""],
    "    <slot>\n      <slot:key>date-posted</slot:key>\n      <slot:value type=\"gdate\">\n        <gdate>", end,
    "</gdate>\n      </slot:value>\n    </slot>\n  </trn:slots>\n  <trn:splits>\n", splitXML /@ t["splits"],
    "  </trn:splits>\n</gnc:transaction>\n"];
  lastPos = Last[StringPosition[raw, "</gnc:transaction>\n"]][[2]];
  newRaw = StringInsert[raw, StringJoin[txXML /@ proposed], lastPos + 1];
  countRe = "<gnc:count-data cd:type=\"transaction\">" ~~ n : DigitCharacter .. ~~ "</gnc:count-data>";
  If[Length@StringCases[raw, countRe] != 1, fail["transaction count not found once"]];
  newRaw = StringReplace[newRaw, countRe :> "<gnc:count-data cd:type=\"transaction\">" <> ToString[FromDigits[n] + Length[proposed]] <> "</gnc:count-data>"];
  (* write to a temporary file; it must parse and hold the old transactions plus the new before it is copied out *)
  tmp = FileNameJoin[{$TemporaryDirectory, "LFYearEndClose_" <> guid[] <> ".gnucash"}];
  bytes = StringToByteArray[newRaw, "UTF-8"];
  If[b["gzip"], Export[tmp, FromCharacterCode[Normal[bytes]], {"GZIP", "String"}],
   BinaryWrite[tmp, Normal[bytes]]; Close[tmp]];
  With[{x = If[b["gzip"], Import[tmp, {"GZIP", "XML"}], Import[tmp, "XML"]]},
   If[Length@Cases[x, XMLElement[t_ /; local[t] === "transaction", _, _], Infinity] != Length[txns] + Length[proposed],
    DeleteFile[tmp]; fail["re-read of the new book"]]];
  If[FileExistsQ[outFile], DeleteFile[tmp]; Print["Not overwriting: ", outFile]; Throw[7]];
  CopyFile[tmp, outFile]; DeleteFile[tmp];
  Print["Wrote ", outFile, ": ", Length[proposed], " transactions added, ", Length[txns] + Length[proposed], " in all",
   If[b["gzip"], " (gzip, as the input)", ""], ".\nReview it, then replace the book yourself with GnuCash closed."];
  0];

End[];
EndPackage[];
