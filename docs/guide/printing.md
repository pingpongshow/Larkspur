# Printing and PDF

[Help](README.md) › Printing and PDF

## Adding a printer

Printers on your network are usually found by themselves and need no driver. To add one, open
**Settings › Printers**, or click **+** in **Print Center**:

- printers on the network appear under **In This Network**; click **Add** beside one
- **Add Printer…** shows the printers nearby, also those on USB and older ones in the network,
  and adds one by its address: an IP address or a name such as `printer.local`, with **IPP** for
  modern printers or **HP Jetdirect – Socket** for older ones

**Use** says which driver prints. **Auto Select** needs none for a modern printer, and picks the
best one there is for an older one. Larkspur has drivers for many printers of HP, Brother, Canon,
Epson and others. **Select Software…** lists them all to choose one, and the generic PostScript
and PCL drivers fit most laser printers.

Settings shows what is waiting, can print a test page, and explains in plain words when
something is wrong (out of paper, offline and so on).

## Printing

![The print dialog](../images/print-dialog.png)

Choose **File › Print…** (⌘P). The same dialog is in every Larkspur app.

- **Printer**, **copies**, **paper size** and **orientation**.
- **Pages:** all, or a range such as `1–3, 7`. The dialog says how many pages there are.
- **Print on both sides**, if the printer can.

## Saving as a PDF

Every app that prints can save a PDF instead, even without a printer:

- In the print dialog, click **Save as PDF…** and choose where.
- In Browser, **File › Export as PDF…** saves the page at once, with its text as real text.

A PDF keeps the paper size and orientation you chose.

## Print Center

**Print Center** (in Utilities) shows what is waiting on all printers or one, and what was
printed before. Documents can be held, moved to the front or cancelled; printers can be paused.

Printers are managed here too: **+** in the toolbar adds one found in the network or one by its
address, and right-clicking a printer in the sidebar (or the **Printer** menu) renames it,
makes it the default, prints a test page or removes it.

**Supply Levels** (the drop in the toolbar, or **Printer › Supply Levels…**) shows how much ink
or toner is left and how full the waste tank is, as the printer itself reports it.

![Print Center](../images/print-center.png)
