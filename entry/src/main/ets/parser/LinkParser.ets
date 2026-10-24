import { ParsedMedia } from '../model/ParsedMedia';

export default interface LinkParser {
  readonly platformName: string;
  canHandle(url: string): boolean;
  parse(shareText: string): Promise<ParsedMedia>;
}
