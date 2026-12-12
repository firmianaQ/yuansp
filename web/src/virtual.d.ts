declare module 'virtual:yuansp-docs' {
  const pages: Array<{
    slug: string;
    title: string;
    file: string;
    headings: Array<{text: string; key: string}>;
    html: string;
  }>;
  export default pages;
}
