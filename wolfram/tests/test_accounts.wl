(* ::Package:: *)
(* Tests for LedgerForgeAccounts against a fictional LLP, Example Orchard LLP, built here as GnuCash XML.
   Run:  wolframscript -script wolfram/tests/test_accounts.wl
   Two 12-month periods. The book is generated with only the ordinary transactions; the year-end
   close of each period is posted by LFYearEndClose, and the figures are then read from the closed
   book. Every expected value below was worked by hand from the transactions (see the comments).
   Exit code 0 if every test passes, 1 otherwise. *)

$here = DirectoryName[$InputFileName];
Get[FileNameJoin[{ParentDirectory[$here], "LedgerForgeAccounts.wl"}]];
$tmp = CreateDirectory[];

(* ---------- the fictional book ---------- *)
$accounts = {
   "Assets" -> "ASSET", "Assets:Bank" -> "BANK", "Assets:Equipment" -> "ASSET",
   "Assets:Equipment:Equipment depreciation" -> "ASSET",
   "VAT" -> "ASSET", "VAT:Input" -> "ASSET",
   "Liabilities" -> "LIABILITY", "Liabilities:Accounts Payable" -> "PAYABLE",
   "Liabilities:Members Loans" -> "LIABILITY", "Liabilities:Members Loans:Ann loan" -> "LIABILITY",
   "Liabilities:Members Loans:Bob loan" -> "LIABILITY",
   "Equity" -> "EQUITY", "Equity:Capital" -> "EQUITY", "Equity:Capital:Ann capital" -> "EQUITY",
   "Equity:Capital:Bob capital" -> "EQUITY",
   "Income" -> "INCOME", "Income:Sales" -> "INCOME",
   "Expenses" -> "EXPENSE", "Expenses:Materials" -> "EXPENSE", "Expenses:Insurance" -> "EXPENSE",
   "Expenses:Depreciation" -> "EXPENSE", "Expenses:Unrecoverable VAT" -> "EXPENSE"};
(* {date, description, {{account, pence}, ...}}: debit positive *)
$txns = {
   {"2024-04-01", "Members introduce capital", {{"Assets:Bank", 1000000}, {"Equity:Capital:Ann capital", -500000}, {"Equity:Capital:Bob capital", -500000}}},
   {"2024-05-01", "Tractor", {{"Assets:Equipment", 600000}, {"Assets:Bank", -600000}}},
   {"2024-06-01", "Apples", {{"Assets:Bank", 400000}, {"Income:Sales", -400000}}},
   {"2024-07-01", "Fertiliser & <mulch>", {{"Expenses:Materials", 100000}, {"VAT:Input", 20000}, {"Assets:Bank", -120000}}},
   {"2024-08-01", "Insurance", {{"Expenses:Insurance", 30000}, {"Assets:Bank", -30000}}},
   {"2024-09-01", "Loan from Ann", {{"Assets:Bank", 50000}, {"Liabilities:Members Loans:Ann loan", -50000}}},
   {"2025-05-01", "Apples", {{"Assets:Bank", 500000}, {"Income:Sales", -500000}}},
   {"2025-06-01", "Fertiliser", {{"Expenses:Materials", 150000}, {"Assets:Bank", -150000}}},
   {"2025-07-01", "Insurance", {{"Expenses:Insurance", 32045}, {"Assets:Bank", -32045}}},
   {"2025-08-01", "Loan from Bob", {{"Assets:Bank", 25000}, {"Liabilities:Members Loans:Bob loan", -25000}}},
   {"2025-09-01", "Seed, invoice unpaid", {{"Expenses:Materials", 18000}, {"Liabilities:Accounts Payable", -18000}}}};

guidFor[s_] := StringTake[Hash[s, "SHA256", "HexString"], 32];
accXML[name_, type_] := StringJoin["<gnc:account version=\"2.0.0\">\n  <act:name>", Last@StringSplit[name, ":"],
   "</act:name>\n  <act:id type=\"guid\">", guidFor[name], "</act:id>\n  <act:type>", type, "</act:type>\n",
   "  <act:commodity>\n    <cmdty:space>CURRENCY</cmdty:space>\n    <cmdty:id>GBP</cmdty:id>\n  </act:commodity>\n",
   "  <act:parent type=\"guid\">", guidFor[StringRiffle[Most@StringSplit[name, ":"], ":"] /. "" -> "Root Account"], "</act:parent>\n</gnc:account>\n"];
esc[s_] := StringReplace[s, {"&" -> "&amp;", "<" -> "&lt;", ">" -> "&gt;"}];
txXML[{d_, desc_, splits_}, i_] := StringJoin["<gnc:transaction version=\"2.0.0\">\n  <trn:id type=\"guid\">", guidFor["t" <> ToString[i]],
   "</trn:id>\n  <trn:currency>\n    <cmdty:space>CURRENCY</cmdty:space>\n    <cmdty:id>GBP</cmdty:id>\n  </trn:currency>\n",
   "  <trn:date-posted>\n    <ts:date>", d, " 10:59:00 +0000</ts:date>\n  </trn:date-posted>\n",
   "  <trn:description>", esc[desc], "</trn:description>\n  <trn:splits>\n",
   MapIndexed[StringJoin["    <trn:split>\n      <split:id type=\"guid\">", guidFor["s" <> ToString[i] <> "_" <> ToString[#2[[1]]]],
      "</split:id>\n      <split:reconciled-state>n</split:reconciled-state>\n      <split:value>", ToString[#1[[2]]],
      "/100</split:value>\n      <split:quantity>", ToString[#1[[2]]], "/100</split:quantity>\n      <split:account type=\"guid\">",
      guidFor[#1[[1]]], "</split:account>\n    </trn:split>\n"] &, splits],
   "  </trn:splits>\n</gnc:transaction>\n"];
bookXML = StringJoin["<?xml version=\"1.0\" encoding=\"utf-8\" ?>\n<gnc-v2\n",
   StringRiffle["     xmlns:" <> # <> "=\"http://www.gnucash.org/XML/" <> # <> "\"" & /@
     {"gnc", "act", "book", "cd", "cmdty", "slot", "split", "trn", "ts"}, "\n"], ">\n",
   "<gnc:count-data cd:type=\"book\">1</gnc:count-data>\n<gnc:book version=\"2.0.0\">\n<book:id type=\"guid\">", guidFor["book"], "</book:id>\n",
   "<gnc:count-data cd:type=\"account\">", ToString[Length[$accounts] + 1], "</gnc:count-data>\n",
   "<gnc:count-data cd:type=\"transaction\">", ToString[Length[$txns]], "</gnc:count-data>\n",
   "<gnc:account version=\"2.0.0\">\n  <act:name>Root Account</act:name>\n  <act:id type=\"guid\">", guidFor["Root Account"],
   "</act:id>\n  <act:type>ROOT</act:type>\n</gnc:account>\n",
   accXML @@@ $accounts, MapIndexed[txXML[#1, #2[[1]]] &, $txns], "</gnc:book>\n</gnc-v2>\n"];
$book0 = FileNameJoin[{$tmp, "orchard.gnucash"}];
Export[$book0, bookXML, "Text", CharacterEncoding -> "UTF8"];

(* ---------- configuration (what a consumer keeps privately) ---------- *)
$cfg = <|"entity" -> "Example Orchard LLP", "number" -> "OC000000",
   "closingPatterns" -> {"Closing book", "Transfer depreciation"},
   "turnover" -> "Income:Sales", "costOfSales" -> {"Expenses:Materials"}, "expensesRoot" -> "Expenses",
   "notAdmin" -> {"Expenses:Depreciation"}, "depreciationExpense" -> "Expenses:Depreciation",
   "interest" -> {"Income:Interest"}, "tax" -> {"Taxes"}, "remuneration" -> "Emoluments:Members Remuneration",
   "fixedAssets" -> <|"equipment" -> {"Assets:Equipment"}|>,
   "depreciationAccounts" -> <|"equipment" -> "Assets:Equipment:Equipment depreciation"|>,
   "depreciationRates" -> <|"equipment" -> 1/4|>,
   "cash" -> {"Assets:Bank"}, "debtors" -> {"VAT:Input"}, "vatDue" -> "VAT:Input",
   "assetsRoot" -> "Assets", "liabilitiesRoot" -> "Liabilities", "memberLoansRoot" -> "Liabilities:Members Loans",
   "accrualsMatch" -> "Accru", "alsoCreditors" -> {"VAT:Output"}, "tradeCreditors" -> {"Liabilities:Accounts Payable"},
   "equityRoot" -> "Equity", "capitalRoot" -> "Equity:Capital", "alsoOtherReserves" -> {},
   "members" -> {<|"key" -> "ann", "loan" -> "Liabilities:Members Loans:Ann loan", "capital" -> "Equity:Capital:Ann capital", "share" -> 1/2|>,
     <|"key" -> "bob", "loan" -> "Liabilities:Members Loans:Bob loan", "capital" -> "Equity:Capital:Bob capital", "share" -> 1/2|>},
   "plRoots" -> {"Income", "Expenses", "Emoluments", "Taxes"},
   (* year-end close *)
   "assets" -> {<|"label" -> "Equipment", "word" -> "equipment", "rate" -> 1/4, "cost" -> "Assets:Equipment",
       "dep" -> "Assets:Equipment:Equipment depreciation", "nbv" -> {"Assets:Equipment"}|>},
   "transferOrder" -> {"Equipment"}, "vatInput" -> "VAT:Input", "vatExpense" -> "Expenses:Unrecoverable VAT",
   "closeMembers" -> {<|"name" -> "Ann", "share" -> 1/2, "loan" -> "Liabilities:Members Loans:Ann loan", "capital" -> "Equity:Capital:Ann capital"|>,
     <|"name" -> "Bob", "share" -> 1/2, "loan" -> "Liabilities:Members Loans:Bob loan", "capital" -> "Equity:Capital:Bob capital"|>},
   "balanceLoans" -> True, "closeTo" -> "Equity:Capital",
   "closingDescription" -> "Closing books at <start>-<end> period end (<months> months to <endLong>)"|>;

(* ---------- the closes ---------- *)
$book1 = FileNameJoin[{$tmp, "orchard_1.gnucash"}]; $book2 = FileNameJoin[{$tmp, "orchard_2.gnucash"}];
codes = {
   LFYearEndClose[$book0, "2024-04-01", "2025-03-31", Append[$cfg, "vatWriteOffPence" -> 0], "DryRun" -> True],
   LFYearEndClose[$book0, "2024-04-01", "2025-03-31", Append[$cfg, "vatWriteOffPence" -> 0], "Output" -> $book1],
   LFYearEndClose[$book1, "2024-04-01", "2025-03-31", Append[$cfg, "vatWriteOffPence" -> 0], "Output" -> FileNameJoin[{$tmp, "x.gnucash"}]],
   LFYearEndClose[$book1, "2025-04-01", "2026-03-31", Append[$cfg, "vatWriteOffPence" -> 2000], "Output" -> $book2],
   LFYearEndClose[$book1, "2025-04-01", "2026-03-31", Append[$cfg, "vatWriteOffPence" -> 2000], "Output" -> $book2],
   LFYearEndClose[$book1, "2025-04-01", "2026-03-31", Append[$cfg, "vatWriteOffPence" -> 30000], "DryRun" -> True]};

b2 = LFLoadBook[$book2, $cfg["closingPatterns"]];
cur = LFFigures[b2, $cfg, 20250401, 20260331, 12, 20250331];
prev = LFFigures[b2, $cfg, 20240401, 20250331, 12, 20240331];
(* the display figures come from the JSON, as a consumer's report does *)
Scan[LFWriteJSON[FileNameJoin[{$tmp, #[[1]]}], #[[2]]] &, {{"cur.json", cur}, {"prev.json", prev}}];
curJ = Import[FileNameJoin[{$tmp, "cur.json"}], "RawJSON"]; prevJ = Import[FileNameJoin[{$tmp, "prev.json"}], "RawJSON"];
disp = LFCastDisplay[curJ, prevJ];
closingDescs = Select[b2["transactions"], MemberQ[{20250331, 20260331}, #date] &][[All, "description"]];

(* Worked by hand.
   Period 1 (to 31 Mar 2025): sales 4,000; materials 1,000; insurance 300; no depreciation (opening NBV nil);
   profit 2,700, 1,350 each. Loans: Ann 500 balanced to 250 each. Bank 10,000 - 6,000 + 4,000 - 1,200 - 300 + 500 = 7,000.
   Period 2 (to 31 Mar 2026): sales 5,000; materials 1,500 + 180 = 1,680; insurance 320.45 + VAT written off 20 = 340.45;
   depreciation 25% x 6,000 = 1,500; profit 1,479.55, split 739.77 Ann and 739.78 Bob in the book (odd penny to the last).
   Bank 7,000 + 5,000 - 1,500 - 320.45 + 250 = 10,429.55. VAT 200 - 20 = 180. Payable 180.
   Loans Ann 250, Bob 500, balanced to 375 each. Capital 6,350 + 739.77 and 6,350 + 739.78 = 14,179.55.
   Net assets 4,500 + 10,429.55 + 180 - 180 = 14,929.55 = loans 750 + capital 14,179.55. *)
expected = <|
   "2026-03-31" -> <|
     "pl" -> <|"turnover" -> 5000., "costOfSales" -> -1680., "grossProfit" -> 3320., "admin" -> -340.45, "depreciation" -> -1500., "profit" -> 1479.55|>,
     "balanceSheet" -> <|"fixed" -> 4500., "cash" -> 10429.55, "debtors" -> 180., "creditors" -> 180., "tradeCreditors" -> 180.,
       "netAssets" -> 14929.55, "loans" -> 750., "capital" -> 14179.55|>,
     "depreciationByAsset" -> <|"equipment" -> 1500.|>, "fixedAssetsClose" -> <|"equipment" -> 4500.|>,
     "members" -> <|"ann" -> <|"open" -> 6600., "close" -> 7464.77, "loanMovement" -> 125.|>,
       "bob" -> <|"open" -> 6600., "close" -> 7464.78, "loanMovement" -> 125.|>|>|>,
   "2025-03-31" -> <|
     "pl" -> <|"turnover" -> 4000., "costOfSales" -> -1000., "admin" -> -300., "depreciation" -> 0., "profit" -> 2700.|>,
     "balanceSheet" -> <|"fixed" -> 6000., "cash" -> 7000., "debtors" -> 200., "netAssets" -> 13200., "loans" -> 500., "capital" -> 12700.|>,
     "fixedAssetsClose" -> <|"equipment" -> 6000.|>|>,
   "printed" -> <|"bs_netAssets" -> 14930, "bs_membersInterests" -> 14930, "pl_profit" -> 1480, "m_ann_share" -> 740,
     "m_bob_share" -> 740, "m_ann_close" -> 7465, "m_bob_close" -> 7465, "fa_equipment_dep" -> -1500, "plp_profit" -> 2700|>|>;

tests = Flatten@{
   VerificationTest[codes, {0, 0, 8, 0, 7, 9}, TestID -> "close exit codes: dry run, done, already closed, done, exists, VAT check"],
   VerificationTest[Count[b2["transactions"], t_ /; MemberQ[t["keys"], "book_closing"]], 4, TestID -> "two closing transactions per period"],
   VerificationTest[closingDescs, {"Balancing loan transfer",
      "Closing books at 2024-2025 period end (12 months to 31 March 2025)",
      "Closing books at 2024-2025 period end (12 months to 31 March 2025)", "Allocation of capital",
      "Depreciation 12 months 1 Apr 2025 - 31 Mar 2026", "Transfer depreciation to capital a/c for equipment",
      "Unclaimed VAT to be written off", "Balancing loan transfer",
      "Closing books at 2025-2026 period end (12 months to 31 March 2026)",
      "Closing books at 2025-2026 period end (12 months to 31 March 2026)", "Allocation of capital"},
     TestID -> "year-end transactions, in order"],
   VerificationTest[Total[LFBalanceAt[b2, 20260331, LFUnder[{"Income", "Expenses"}]]], 0, TestID -> "income and expenses closed"],
   VerificationTest[{LFBalanceAt[b2, 20260331, # === "Equity:Capital:Ann capital" &], LFBalanceAt[b2, 20260331, # === "Equity:Capital:Bob capital" &]},
     {-708977/100, -708978/100}, TestID -> "odd penny to the last member"],
   VerificationTest[LFLoadBook[$book0]["transactions"][[4, "description"]], "Fertiliser & <mulch>", TestID -> "XML entities read"],
   LFStructuralTests[cur, prev, $cfg],
   LFExpectedTests[cur, prev, disp, expected],
   LFCastTests[disp, Keys[curJ["fixedAssets"]], Keys[curJ["members"]]],
   VerificationTest[LFFormat /@ {0, -1234.5, 1234567.49, 0.4}, {"-", "(1,235)", "1,234,567", "-"}, TestID -> "format"]};
failures = LFRunTests[tests, "tests"];

(* gzip books read the same *)
Export[FileNameJoin[{$tmp, "orchard_gz.gnucash"}], Import[$book2, "String"], {"GZIP", "String"}];
gzOK = LFLoadBook[FileNameJoin[{$tmp, "orchard_gz.gnucash"}], $cfg["closingPatterns"]]["transactions"] === b2["transactions"];
Print[If[gzOK, "PASS  ", "FAIL  "], "gzip book reads the same"];

(* the demo template renders, if WeasyPrint is installed (WEASYPRINT, else weasyprint on PATH) *)
weasy = Replace[Environment["WEASYPRINT"], $Failed :> Quiet@Check[StringTrim@RunProcess[{"/bin/sh", "-c", "command -v weasyprint"}, "StandardOutput"], ""]];
renderFail = 0;
If[StringQ[weasy] && weasy =!= "" && FileExistsQ[weasy],
  Module[{slots = LFFormat /@ disp, html = FileNameJoin[{$tmp, "demo.html"}], pdf = FileNameJoin[{$tmp, "demo.pdf"}], r},
   slots = Join[slots, <|"entity" -> $cfg["entity"], "number" -> $cfg["number"], "period_end" -> "31 March 2026",
      "year" -> "2026", "prior_year" -> "2025", "body_class" -> "draft", "build_hash" -> "test"|>];
   r = LFRender[weasy, FileNameJoin[{ParentDirectory[$here], "templates", "llp_micro_entity_demo.html"}], slots, html, pdf];
   If[r =!= 0, renderFail = 1,
    renderFail = If[LFCheckPDF[pdf, 2, {"Example Orchard LLP", "OC000000", "14,930", "(1,500)", "1,480"}] === 0, 0, 1]];
   Print[If[renderFail == 0, "PASS  ", "FAIL  "], "demo template renders and checks"]],
  Print["SKIP  demo template (WeasyPrint not found; set WEASYPRINT)"]];

DeleteDirectory[$tmp, DeleteContents -> True];
Exit[If[failures == 0 && gzOK && renderFail == 0, 0, 1]];
