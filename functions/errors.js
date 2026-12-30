/** An answer for the phone. `message` is shown to the customer; `cause` and `detail` only go to the log. */
export class HttpError extends Error {
  constructor(status, message, { reason, cause, detail } = {}) {
    super(message, cause ? { cause } : undefined);
    this.status = status;
    this.reason = reason;
    this.detail = detail;
  }
}
