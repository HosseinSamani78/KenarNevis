/** Strip `<script>` tags from backend-rendered HTML before mounting into the DOM. */
export function stripUnsafeTags(html: string): string {
  return html.replace(/<script[\s\S]*?>[\s\S]*?<\/script>/gi, '');
}
