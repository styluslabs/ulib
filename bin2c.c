// bin2c: convert binary file to C array, equivalent to `xxd -i` (for platforms w/o xxd, e.g. Windows)
// usage: bin2c <input file> <output file>
// - array name is input file name w/o directory, w/ non-alphanumeric chars replaced by '_', e.g. Roboto-Regular.ttf
//  -> unsigned char Roboto_Regular_ttf[]; unsigned int Roboto_Regular_ttf_len
#include <stdio.h>
#include <string.h>
#include <ctype.h>

int main(int argc, char* argv[])
{
  if(argc != 3) { fprintf(stderr, "usage: bin2c <input file> <output file>\n"); return 2; }
  FILE* fin = fopen(argv[1], "rb");
  if(!fin) { fprintf(stderr, "bin2c: unable to open %s\n", argv[1]); return 1; }
  FILE* fout = fopen(argv[2], "w");
  if(!fout) { fprintf(stderr, "bin2c: unable to open %s\n", argv[2]); fclose(fin); return 1; }

  const char* base = argv[1];
  for(const char* s = argv[1]; *s; ++s) {
    if(*s == '/' || *s == '\\') base = s + 1;
  }
  char name[256];
  size_t ii = 0;
  for(; base[ii] && ii < sizeof(name) - 1; ++ii)
    name[ii] = isalnum((unsigned char)base[ii]) ? base[ii] : '_';
  name[ii] = '\0';

  fprintf(fout, "unsigned char %s[] = {", name);
  unsigned long n = 0;
  int c;
  for(; (c = fgetc(fin)) != EOF; ++n)
    fprintf(fout, "%s0x%02x", n == 0 ? "\n  " : n % 16 ? "," : ",\n  ", c);
  fprintf(fout, "\n};\nunsigned int %s_len = %lu;\n", name, n);

  int err = ferror(fin) || ferror(fout);
  fclose(fin);
  if(fclose(fout) != 0 || err) {
    fprintf(stderr, "bin2c: error writing %s\n", argv[2]);
    remove(argv[2]);
    return 1;
  }
  return 0;
}
