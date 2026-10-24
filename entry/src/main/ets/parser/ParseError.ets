export enum ParseErrorCode {
  LINK_NOT_FOUND = 'LINK_NOT_FOUND',
  UNSUPPORTED_PLATFORM = 'UNSUPPORTED_PLATFORM',
  ITEM_ID_NOT_FOUND = 'ITEM_ID_NOT_FOUND',
  NETWORK_ERROR = 'NETWORK_ERROR',
  PARSE_RULE_FAILED = 'PARSE_RULE_FAILED'
}

export class ParseError extends Error {
  code: ParseErrorCode;
  detail: string;

  constructor(code: ParseErrorCode, detail: string = '') {
    super(detail.length > 0 ? detail : code);
    this.code = code;
    this.detail = detail;
  }
}
