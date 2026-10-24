import { ParsedMedia } from '../model/ParsedMedia';
import { ParseError, ParseErrorCode } from './ParseError';
import LinkParser from './LinkParser';
import DouyinParser from './DouyinParser';
import { extractUrls } from '../common/ShareTextUtil';

const parsers: LinkParser[] = [new DouyinParser()];

export async function parseShareText(shareText: string): Promise<ParsedMedia> {
  const urls = extractUrls(shareText);
  if (urls.length === 0) {
    throw new ParseError(ParseErrorCode.LINK_NOT_FOUND);
  }
  const url = urls[0];
  let matched: LinkParser | undefined = undefined;
  for (const p of parsers) {
    if (p.canHandle(url)) {
      matched = p;
      break;
    }
  }
  if (!matched) {
    throw new ParseError(ParseErrorCode.UNSUPPORTED_PLATFORM, url);
  }
  return matched.parse(shareText);
}
