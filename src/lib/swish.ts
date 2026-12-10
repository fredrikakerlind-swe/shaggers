/**
 * Link that opens the Swish app with number, amount and message filled in.
 * Uses Swish's official "prefilled payment" link format (the same format
 * Swish QR codes use). Works for private Swish numbers.
 */
export function swishUrl(number: string, amount: number, message: string) {
  const params = new URLSearchParams({
    sw: number.replace(/[^\d+]/g, ""),
    amt: String(amount),
    cur: "SEK",
    msg: message.slice(0, 50),
    src: "qr",
  });
  return `https://app.swish.nu/1/p/sw/?${params.toString()}`;
}
