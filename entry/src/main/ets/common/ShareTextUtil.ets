const URL_PATTERN: RegExp = /https?:\/\/[^\s"'<>()\[\]{}，。；、！？]+/g;
const TRAILING_PUNCT: string = '.,;:!?)]}，。；：！？、\'"';

export function extractUrls(text: string): string[] {
  const results: string[] = [];
  const matches = text.match(URL_PATTERN);
  if (!matches) {
    return results;
  }
  for (const raw of matches) {
    let url = raw;
    while (url.length > 0 && TRAILING_PUNCT.indexOf(url[url.length - 1]) >= 0) {
      url = url.substring(0, url.length - 1);
    }
    if (url.length > 0) {
      results.push(url);
    }
  }
  return results;
}
