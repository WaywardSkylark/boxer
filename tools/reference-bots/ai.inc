// SPDX-License-Identifier: GPL-2.0-or-later
int botDeveloper;
float AAS_Time(void) { return 10; }
void QDECL Log_Write(char *fmt,...) {}
void QDECL Log_WriteTimeStamped(char *fmt,...) {}
static unsigned bits(float value) { unsigned u; memcpy(&u,&value,4); return u; }
static void test_ai(void) {
    extern void steer_records(void);
    steer_records();
    if(BotSetupChatAI() || BotSetupWeaponAI()!=0) abort();
    int chat=BotAllocChatState();
    BotSetChatName(chat,"test",0);
    srand(42);
    char *messages[]={"hello test", "help", "test is strange", "good game", "bye", "who are you", "yes", "no"};
    for(int i=0;i<8;i++) {
        char out[256];
        int ok=BotReplyChat(chat,messages[i],1,1,"a","b","c","d","e","f","g","h");
        BotGetChatMessage(chat,out,sizeof out);
        printf("reply %d %s\n",ok,out);
    }
    printf("draw %d\n",rand());
    BotFreeChatState(chat);
    for(int i=0;i<count;i++) {
        char *name=files[i].name;
        if(strlen(name)<5||strncmp(name,"bots/",5)) continue;
        char *suffix=name+strlen(name)-4;
        if(!strcmp(suffix,"_t.c")) {
            source_t *src=LoadSourceFile(name);
            token_t t;
            if(!src || !PC_ReadToken(src,&t) || !PC_ReadToken(src,&t)) abort();
            StripDoubleQuotes(t.string);
            FreeSource(src);
            int cs=BotAllocChatState();
            if(BotLoadChatFile(cs,name,t.string)) { printf("rejected %s\n",name); BotFreeChatState(cs); continue; }
            srand(123);
            char *keys[]={"game_enter","kill_insult","death_insult","random_misc","game_exit"};
            for(int k=0;k<5;k++) {
                printf("chat %s %s %d\n",name,keys[k],BotNumInitialChats(cs,keys[k]));
                for(int j=0;j<4;j++) {
                    char text[256];
                    BotInitialChat(cs,keys[k],j%2,"a","b","c","d","e","f","g","h");
                    BotGetChatMessage(cs,text,sizeof text);
                    printf("%s\n",text);
                }
            }
            printf("draw %d\n",rand());
            BotFreeChatState(cs);
        }
        if(!strcmp(suffix,"_c.c")) {
            for(int j=1;j<=5;j++) {
                int id=BotLoadCharacter(name,j);
                if(!id) abort();
                bot_character_t *c=BotCharacterFromHandle(id);
                printf("char %s %d\n",name,j);
                for(int k=0;k<80;k++) {
                    bot_characteristic_t *v=&c->c[k];
                    if(v->type==CT_FLOAT) printf("%d f %u\n",k,bits(v->value._float));
                    if(v->type==CT_INTEGER) printf("%d i %d\n",k,v->value.integer);
                    if(v->type==CT_STRING) printf("%d s %s\n",k,v->value.string);
                }
            }
            BotShutdownCharacters();
        }
        if(strcmp(suffix,"_i.c") && strcmp(suffix,"_w.c")) continue;
        if(!strcmp(name,"bots/cadaver_i.c")) continue; // missing FS_ARMOR
        weightconfig_t *wc=ReadWeightConfig(name);
        if(!wc) abort();
        int ws=0;
        if(!strcmp(suffix,"_w.c")) {
            ws=BotAllocWeaponState();
            if(BotLoadWeaponWeights(ws,name)!=0) abort();
        }
        printf("weights %s\n",name);
        srand(123);
        for(int j=0;j<8;j++) {
            int inv[256];
            for(int k=0;k<256;k++) inv[k]=j?(k*31+j*17)%150:0;
            for(int k=0;k<wc->numweights;k++) {
                float value=FuzzyWeight(inv,wc,k);
                float sampled=FuzzyWeightUndecided(inv,wc,k);
                printf("%s %u %u\n",wc->weights[k].name,bits(value),bits(sampled));
            }
            if(ws) printf("weapon %d\n",BotChooseBestFightWeapon(ws,inv));
        }
        if(ws) BotFreeWeaponState(ws);
    }
}
