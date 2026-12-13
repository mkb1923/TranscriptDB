using System.Text;

namespace TranscriptWeb.Services;

/// <summary>Fixed QR version 5, level L, byte mode. Single block with 26 Reed-Solomon symbols.</summary>
public static class VerificationQr
{
    public static bool[,] Encode(string url)
    {
        const int n=37;
        byte[] bytes=Encoding.UTF8.GetBytes(url);
        if(bytes.Length>106) throw new ArgumentException("Verification URL is too long.");
        var stream=new List<bool>();
        void Bits(int value,int count){for(int i=count-1;i>=0;i--)stream.Add(((value>>i)&1)!=0);}
        Bits(4,4);Bits(bytes.Length,8);
        foreach(byte b in bytes) Bits(b,8);
        Bits(0,4);
        for(int i=0;stream.Count<108*8;i++) Bits(i%2==0?236:17,8);
        static int Mul(int x,int y){
            int z=0;
            for(;y!=0;y>>=1){if((y&1)!=0)z^=x;x=(x<<1)^((x&128)==0?0:285);}
            return z;
        }
        var poly=new int[27];poly[0]=1;
        int root=1;
        for(int i=0;i<26;i++){
            for(int j=i+1;j>=1;j--)poly[j]^=Mul(poly[j-1],root);
            root=Mul(root,2);
        }
        var code=new int[134];
        for(int i=0;i<864;i++) code[i/8]|=(stream[i]?1:0)<<(7-i%8);
        for(int i=0;i<108;i++){
            int lead=code[i];
            for(int j=0;j<=26;j++)code[i+j]^=Mul(poly[j],lead);
        }
        for(int i=108;i<134;i++)Bits(code[i],8);
        var black=new bool[n,n];var fixedCell=new bool[n,n];
        void Set(int x,int y,bool b){if(x<0||x>=n||y<0||y>=n)return;black[x,y]=b;fixedCell[x,y]=true;}
        for(int i=0;i<n;i++){Set(6,i,i%2==0);Set(i,6,i%2==0);}
        foreach(var (cx,cy) in new[]{(3,3),(n-4,3),(3,n-4),(30,30)}){
            bool align=cx==30;
            int r=align?2:4;
            for(int x=-r;x<=r;x++)for(int y=-r;y<=r;y++){
                int d=Math.Max(Math.Abs(x),Math.Abs(y));
                Set(cx+x,cy+y,align?d!=1:d!=2&&d!=4);
            }
        }
        // L, mask 0, including BCH format bits.
        bool F(int i)=>(0x77C4&(1<<i))!=0;
        for(int i=0;i<6;i++)Set(8,i,F(i));
        Set(8,7,F(6));Set(8,8,F(7));Set(7,8,F(8));
        for(int i=9;i<15;i++)Set(14-i,8,F(i));
        for(int i=0;i<8;i++)Set(n-1-i,8,F(i));
        for(int i=8;i<15;i++)Set(8,n-15+i,F(i));
        Set(8,n-8,true);
        int index=0;
        bool up=true;
        for(int col=n-1;col>=1;col-=2){
            if(col==6)col--;
            for(int step=0;step<n;step++)for(int h=0;h<2;h++){
                int x=col-h,y=up?n-1-step:step;
                if(fixedCell[x,y])continue;
                black[x,y]=(index<stream.Count && stream[index])^((x+y)%2==0);
                index++;
            }
            up=!up;
        }
        if(index!=1079)throw new InvalidOperationException("QR cell count");
        return black;
    }
    public static string Svg(string url)
    {
        var bits=Encode(url);
        var svg=new StringBuilder("<svg xmlns='http://www.w3.org/2000/svg' width='180' height='180' viewBox='0 0 45 45'><rect width='45' height='45' fill='white'/><path d='");
        for(int y=0;y<37;y++)for(int x=0;x<37;x++)if(bits[x,y])svg.Append($"M{x+4} {y+4}h1v1h-1z");
        return svg.Append("'/></svg>").ToString();
    }
}
